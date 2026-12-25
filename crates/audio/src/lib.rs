//! The sound card, owned by the host rather than the kernel.
//!
//! The kernel renders PCM on the caller's clock (`Speaker::mix`, or `Shared::audio_pull` for a
//! threaded guest). This crate opens a cpal output stream on a thread of its own and feeds it from
//! whatever the caller pulls. That split is what lets the kernel build without a device stack and
//! every host — desktop window, command line, browser worklet — own its own bottom edge.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use cpal::{FromSample, SizedSample};

/// How many frames one pull may cover. The callback splits anything larger, so the scratch buffer
/// is allocated once and never on the audio thread.
const CHUNK: usize = 4096;

/// A running output stream, kept alive by holding this value.
///
/// The stream itself does not cross threads (cpal's handle is not `Send` on every backend), so it
/// lives on the thread that opened it and this is only the way to stop that thread.
pub struct Output {
    stop: Arc<AtomicBool>,
    join: Option<std::thread::JoinHandle<()>>,
}

impl Drop for Output {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(join) = self.join.take() {
            let _ = join.join();
        }
    }
}

/// Open the default output device at `rate` and fill it from `pull`.
///
/// `pull` is handed an interleaved-stereo buffer and must fill it; a short fill is silence. It runs
/// on the audio thread, so it must not allocate, lock or block — `Shared::audio_pull` and
/// `Pcm::pull` are written for exactly that.
///
/// Returns only after the stream is playing, so a host learns about a missing device here and can
/// still run without sound.
pub fn open<F>(rate: u32, pull: F) -> Result<Output, String>
where
    F: FnMut(&mut [f32]) + Send + 'static,
{
    let stop = Arc::new(AtomicBool::new(false));
    let flag = Arc::clone(&stop);
    let (ready_tx, ready_rx) = std::sync::mpsc::channel();
    let join = std::thread::Builder::new()
        .name("audio".to_string())
        .spawn(move || {
            let result = run(rate, pull, &flag, &ready_tx);
            if let Err(error) = result {
                eprintln!("audio: {error}");
            }
        })
        .map_err(|error| format!("cannot start the audio thread: {error}"))?;
    match ready_rx.recv() {
        Ok(Ok(())) => Ok(Output {
            stop,
            join: Some(join),
        }),
        Ok(Err(error)) => Err(error),
        Err(_) => Err("the audio thread ended before opening a stream".to_string()),
    }
}

/// The rate the default device runs at. A host builds the guest's mixer at this rate, so a clip is
/// not silently resampled (and pitched) by opening the stream at a different one.
pub fn default_rate() -> Result<u32, String> {
    let host = cpal::default_host();
    let device = host
        .default_output_device()
        .ok_or_else(|| "this host has no default output device".to_string())?;
    let config = device
        .default_output_config()
        .map_err(|error| format!("no default output config: {error}"))?;
    Ok(config.sample_rate())
}

/// How much silence a guest's ring should hold before the stream starts: four device blocks.
///
/// A block is the fixed size when the host requests one, and one 10 ms period otherwise — the
/// shared engine's usual period on WASAPI, CoreAudio and ALSA. Four blocks absorb the scheduling
/// jitter between a guest turn and a callback without the hundred milliseconds a fixed guess cost.
pub fn latency_frames(rate: u32) -> Result<u32, String> {
    let host = cpal::default_host();
    let device = host
        .default_output_device()
        .ok_or_else(|| "this host has no default output device".to_string())?;
    let supported = pick_config(&device, rate)?;
    let config = supported.config();
    let block = match config.buffer_size {
        cpal::BufferSize::Fixed(frames) => frames,
        cpal::BufferSize::Default => (config.sample_rate / 100).max(64),
    };
    Ok(block.saturating_mul(8))
}

/// Open the default output device for a threaded guest, pulling from its PCM ring.
pub fn open_shared(shared: Arc<quoin::session::Shared>) -> Result<Output, String> {
    let rate = shared.audio_rate();
    open(rate, move |out| {
        shared.audio_pull(out);
    })
}

fn run<F>(
    rate: u32,
    pull: F,
    stop: &AtomicBool,
    ready: &std::sync::mpsc::Sender<Result<(), String>>,
) -> Result<(), String>
where
    F: FnMut(&mut [f32]) + Send + 'static,
{
    let host = cpal::default_host();
    let device = host
        .default_output_device()
        .ok_or_else(|| "this host has no default output device".to_string())?;
    let supported = pick_config(&device, rate)?;
    let format = supported.sample_format();
    let config = supported.config();
    if config.sample_rate != rate {
        eprintln!(
            "audio: the device runs at {} Hz, the mixer at {rate} Hz",
            config.sample_rate
        );
    }
    let channels = config.channels as usize;
    let opened = match format {
        cpal::SampleFormat::F32 => build::<f32, _>(&device, config.clone(), channels, pull),
        cpal::SampleFormat::I16 => build::<i16, _>(&device, config.clone(), channels, pull),
        cpal::SampleFormat::U16 => build::<u16, _>(&device, config.clone(), channels, pull),
        cpal::SampleFormat::I8 => build::<i8, _>(&device, config.clone(), channels, pull),
        cpal::SampleFormat::U8 => build::<u8, _>(&device, config, channels, pull),
        other => Err(format!(
            "this host's output format {other:?} is not one this mixer renders"
        )),
    };
    let stream = match opened {
        Ok(stream) => stream,
        Err(error) => {
            let _ = ready.send(Err(error.clone()));
            return Err(error);
        }
    };
    if let Err(error) = stream.play() {
        let _ = ready.send(Err(format!("cannot start the output stream: {error}")));
        return Err(format!("cannot start the output stream: {error}"));
    }
    let _ = ready.send(Ok(()));
    // The stream belongs to this thread; holding it here is what keeps it playing.
    while !stop.load(Ordering::Relaxed) {
        std::thread::sleep(Duration::from_millis(50));
    }
    drop(stream);
    Ok(())
}

/// A device configuration whose rate range contains `rate`. Falls back to the device's default
/// configuration — which may run at another rate — rather than refusing to make a sound at all.
fn pick_config(device: &cpal::Device, rate: u32) -> Result<cpal::SupportedStreamConfig, String> {
    if let Ok(mut ranges) = device.supported_output_configs() {
        while let Some(range) = ranges.next() {
            if rate >= range.min_sample_rate() && rate <= range.max_sample_rate() {
                return Ok(range.with_sample_rate(rate));
            }
        }
    }
    device
        .default_output_config()
        .map_err(|error| format!("no default output config: {error}"))
}

fn build<T, F>(
    device: &cpal::Device,
    config: cpal::StreamConfig,
    channels: usize,
    mut pull: F,
) -> Result<cpal::Stream, String>
where
    T: SizedSample + FromSample<f32>,
    F: FnMut(&mut [f32]) + Send + 'static,
{
    let mut scratch = vec![0.0f32; CHUNK * 2];
    device
        .build_output_stream(
            config,
            move |out: &mut [T], _| {
                let frames = out.len() / channels;
                let mut done = 0;
                while done < frames {
                    let n = (frames - done).min(CHUNK);
                    let block = &mut scratch[..n * 2];
                    block.fill(0.0);
                    pull(block);
                    for i in 0..n {
                        let (left, right) = (block[i * 2], block[i * 2 + 1]);
                        for channel in 0..channels {
                            out[(done + i) * channels + channel] =
                                T::from_sample(if channel % 2 == 0 { left } else { right });
                        }
                    }
                    done += n;
                }
            },
            |error| eprintln!("audio stream error: {error}"),
            None,
        )
        .map_err(|error| format!("cannot open an output stream: {error}"))
}
