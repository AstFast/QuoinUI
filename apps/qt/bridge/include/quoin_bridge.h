/* The desktop front end's only door into the emulator core.
 *
 * Everything here crosses a C ABI: no C++ types, no Rust ownership handed over
 * without a matching free function, and no call is safe from more than one
 * thread at a time unless its comment says otherwise.
 */
#ifndef QUOIN_BRIDGE_H
#define QUOIN_BRIDGE_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif
char *quoin_install_games(const char *paths_json, const char *root_utf8);

/* A recorder-local privacy context. Use on one thread; reset when clearing logs
 * or switching privacy modes. Free returned text with quoin_string_free(). */
typedef struct quoin_log_filter quoin_log_filter;
quoin_log_filter *quoin_log_filter_new(void);
void quoin_log_filter_free(quoin_log_filter *filter);
void quoin_log_filter_reset(quoin_log_filter *filter);
char *quoin_log_filter_text(quoin_log_filter *filter, const uint8_t *text, size_t len, bool enabled);

/* One animation frame. `format` is 0 for RGBA8888, the only spelling this
 * bridge produces today. */
typedef struct quoin_frame_info {
    uint32_t width;
    uint32_t height;
    uint32_t presentations;
    uint32_t format;
} quoin_frame_info;

typedef struct quoin_demo quoin_demo;
typedef struct quoin_session quoin_session;

/* A static string; do not free. */
const char *quoin_bridge_version(void);

/* The numeric AVK code a published key name stands for, or 0 when the name
 * is not in the ABI table. */
uint32_t quoin_avk_code(const char *name_utf8);

/* A device document as the core writes it: `path_utf8` names a device file, NULL means the built-in
 * handset. The caller owns the result and releases it with quoin_string_free(). */
char *quoin_device_profile(const char *path_utf8);

/* Whether a device document would load. Empty means yes; otherwise the reader's own words. */
char *quoin_device_check(const char *text_utf8);

/* What a paid-content authorization profile says:
 * {"ok":true,"subscriber":…,"user":…,"default":"deny","apps":[{"id","mode","note"}]}, or
 * {"ok":false,"error":…}. Read through the same reader a run uses, so the page cannot describe a
 * file the engine would reject. Free with quoin_string_free(). */
char *quoin_auth_describe(const char *path_utf8);

/* Whether an authorization document would load. Same contract as quoin_device_check. */
char *quoin_auth_check(const char *text_utf8);

/* Which audio decoders this build carries: {"active":"rust","ffmpeg_built":false,
 * "vgmstream_built":false,"backends":[{"name","label","available"}]}. Free with
 * quoin_string_free(). */
char *quoin_audio_info(void);

/* Bundle `entries` (a JSON array of {"name","source"}) into `target`. Returns the number of files
 * written, or -1 with the reason in quoin_zip_error(). */
int32_t quoin_zip_pack(const char *entries_json, const char *target_utf8);
/* Unpack every file of `archive` into `destination`. Same return contract. */
int32_t quoin_zip_unpack(const char *archive_utf8, const char *destination_utf8);
/* The last zip failure's words, or an empty string. Free with quoin_string_free(). */
char *quoin_zip_error(void);

/* Scan `root_utf8` for .mod files and return a JSON object
 * {"packs":[...],"error":null}. The caller owns the result and releases it
 * with quoin_string_free(). Returns NULL only when the argument is NULL.
 * This is the whole list in one call; the streaming form below is what the
 * window uses, because it paints each pack as it arrives. */
char *quoin_scan(const char *root_utf8);
void quoin_string_free(char *text);

/* A streaming scan. `quoin_scan_begin` walks the tree (cheap, no manifest is
 * opened) and `quoin_scan_total` then answers how many packs there are, so a
 * progress bar has its denominator before the first pack is read.
 * Each `quoin_scan_next` reads exactly one pack and returns it as one JSON
 * object (the same shape as an element of `quoin_scan`'s "packs"), or NULL
 * once the list is exhausted. Free each string with quoin_string_free and the
 * job with quoin_scan_free.
 *
 * `icons_utf8` names the directory the packs' own pictures are written to as
 * PNG (NULL for none). A pack's "icon" is then {"path","width","height"}; a
 * pack whose art this host cannot decode carries "icon":null. */
typedef struct quoin_scan_job quoin_scan_job;
quoin_scan_job *quoin_scan_begin(const char *root_utf8, const char *icons_utf8);
uint32_t quoin_scan_total(quoin_scan_job *job);
char *quoin_scan_next(quoin_scan_job *job);
void quoin_scan_free(quoin_scan_job *job);

/* A synthetic session: animated pixels with no guest module behind them. It
 * exists so the window can be built and measured without running a pack. */
quoin_demo *quoin_demo_new(uint32_t width, uint32_t height);
void quoin_demo_free(quoin_demo *demo);

/* Record one key edge on the demo. The demo owns no guest, so this is the
 * whole effect: the frame paints an input stripe and the window can read the
 * same edge back through the bridge. `modifiers` uses the platform's KB_*
 * bits; `external` is the KB_EXTERNAL bit as a separate flag. */
void quoin_demo_key(quoin_demo *demo, uint32_t code, uint32_t modifiers,
                    uint32_t down, uint32_t external);

/* Copy the current frame into `dst`. `cap` is the buffer size in bytes.
 * Always fills `info`. Returns the number of bytes the frame needs: when that
 * is larger than `cap`, nothing was written and the caller should resize. */
size_t quoin_demo_copy_frame(quoin_demo *demo, uint8_t *dst, size_t cap,
                             quoin_frame_info *info);

/* One Wi-Fi option across the host seam: `kind` 0 carries `word`, `kind` 1 carries a
 * NUL-terminated UTF-16 string in `text`. The id ranges are the BREW `WIFI_OPT_*` ones. */
typedef struct quoin_wifi_opt {
    int32_t id;
    uint32_t kind;
    uint32_t word;
    const uint16_t *text;
} quoin_wifi_opt;

/* One Bluetooth device across the host seam. `address` is the six-byte BD_ADDR in the order the
 * adapter prints it; `name` is NUL-terminated UTF-16 owned by the manager and valid until the next
 * `bt_devices` call. */
typedef struct quoin_bt_device {
    uint8_t address[6];
    uint32_t class_of_device;
    uint32_t paired;
    uint32_t connected;
    const uint16_t *name;
} quoin_bt_device;

/* The platform's radios, as the manager implements them. Every callback may be NULL, which
 * answers the "no radio" shape for that door. `ctx` is the manager's own pointer and is handed
 * back unchanged.
 *
 * `wifi_profiles` and `wifi_load` are called twice — once with a null buffer to ask for the
 * count, once with a buffer of that size — and answer the number of entries they would fill.
 * `wifi_commit` returns non-zero on success. */
typedef struct quoin_radio_host {
    void *ctx;
    size_t (*wifi_profiles)(void *ctx, uint32_t *ids, size_t cap);
    size_t (*wifi_load)(void *ctx, uint32_t id, quoin_wifi_opt *opts, size_t cap);
    uint32_t (*wifi_commit)(void *ctx, uint32_t id, const quoin_wifi_opt *opts,
                            size_t count);
    void (*wifi_statistics)(void *ctx, uint32_t *tx, uint32_t *rx);
    /* `AEEBT_RADIO_*` bits; zero is "this machine has no Bluetooth radio". */
    uint32_t (*bt_radio_state)(void *ctx);
    /* The local adapter's name as NUL-terminated UTF-16, owned by the manager. */
    const uint16_t *(*bt_name)(void *ctx);
    /* Fill up to `cap` devices; returns the number the manager has, as the Wi-Fi two-phase
     * convention above. */
    size_t (*bt_devices)(void *ctx, quoin_bt_device *devices, size_t cap);
    /* Non-zero when guest networking should stay on the machine's own loopback ("internal"). */
    uint32_t (*internal_network)(void *ctx);
    /* Open an RFCOMM stream to `address` on `channel`; non-zero and a handle in `*link` when the
     * stream is up. */
    uint32_t (*spp_open)(void *ctx, const uint8_t *address, uint32_t channel, uint32_t *link);
    /* Read up to `cap` bytes; the count read (zero when nothing has arrived). */
    int32_t (*spp_read)(void *ctx, uint32_t link, uint8_t *buffer, uint32_t cap);
    /* Send bytes; the count accepted. */
    int32_t (*spp_write)(void *ctx, uint32_t link, const uint8_t *data, uint32_t len);
    void (*spp_close)(void *ctx, uint32_t link);
} quoin_radio_host;

/* A real guest session. `quoin_session_new` reads and boots the pack on the
 * calling thread, then hands it to the core's guest thread; it returns NULL and
 * fills `error_out` (free with quoin_string_free) on failure.
 *
 * `color_depth` is the `AEEDeviceInfo::nColorDepth` this run answers (0 leaves it
 * to the device profile). A pack can draw a different way for 16 and 32 and only
 * one of them may fit this host.
 *
 * `radio` is the platform's Wi-Fi/Bluetooth bridge (NULL is a machine with no
 * radio). The manager keeps the context alive for the session's length.
 *
 * `fonts_json` is the window's font selection, `{"normal":"...","bold":"...",
 * "large":"..."}` plus optional cell heights `{"normal_px":16,"large_px":32,
 * "brewfonts_px":[...],"advance_px":8}` (NULL leaves every face to the machine's
 * own font). `advance_px` condenses every installed face horizontally to that
 * advance while keeping its cell height. Those faces are installed before the
 * module loads.
 *
 * `auth_utf8` is the paid-content authorization profile this run answers from
 * (NULL or an empty string is the reference machine: the class is not answered
 * at all and a title that asks for it is refused). The title the allowlist is
 * keyed by is the pack's own file stem, as `quoin --auth-profile` does without
 * `--app-id`; the decision and the simulated subscriber are written to stderr
 * before the guest runs.
 *
 * `premium_utf8` is the window's per-title answer for a paid-content class with
 * no profile at all: `"builtin"` has the host answer the class from its own
 * provider and grant it for this title, and NULL or `"none"` leaves the
 * reference machine. A profile in `auth_utf8` wins when both are given.
 *
 * `lib_utf8` is one library image (an `ipremium.mod`, a 3D library) to load
 * before the pack boots. NULL is none; a library that fails to load fails the
 * session with its reason, because a run that silently dropped it would be a
 * pack failing later for a cause nobody can see. */
quoin_session *quoin_session_new(const char *path_utf8, uint32_t width,
                                 uint32_t height, uint32_t sound,
                                 uint32_t decoder,
                                 const char *device_utf8,
                                 uint32_t color_depth,
                                 const quoin_radio_host *radio,
                                 const char *soundfont_utf8,
                                 const char *fonts_json,
                                 const char *platform_utf8,
                                 const char *carrier_utf8,
                                 const char *auth_utf8,
                                 const char *premium_utf8,
                                 const char *lib_utf8, char **error_out);

/* Convert a TrueType/OpenType file into the bitmap container a run reads, at
 * `size` pixels. Returns JSON: {"ok":true,"cell":16,"glyphs":N,"outsideBmp":0}
 * or {"ok":false,"error":"..."}; free with quoin_string_free. */
char *quoin_font_convert(const char *source_utf8, const char *target_utf8,
                         uint32_t size);

/* What a bitmap font says about itself: {"ok":true,"cell":H,"ascent":A} or
 * {"ok":false,"error":"..."}; free with quoin_string_free. */
char *quoin_font_describe(const char *path_utf8);
void quoin_session_free(quoin_session *session);
void quoin_session_stop(quoin_session *session);
void quoin_session_pause(quoin_session *session, uint32_t paused);

/* Take the next presented frame, if any. `info->format` is 0 (RGBA8888). */
size_t quoin_session_copy_frame(quoin_session *session, uint8_t *dst,
                                size_t cap, quoin_frame_info *info);

/* AVK input. The modifiers/external arguments are carried through to the
 * session; the current core queue still sends them as zero. */
void quoin_session_press(quoin_session *session, uint32_t code,
                         uint32_t modifiers, uint32_t external);
/* One auto-repeat from the host keyboard while `code` is held: an `EVT_KEY` carrying
   `KB_AUTOREPEAT`, as if the device had sent it on its own schedule. */
void quoin_session_repeat(quoin_session *session, uint32_t code,
                          uint32_t modifiers, uint32_t external);

void quoin_session_release(quoin_session *session, uint32_t code,
                           uint32_t modifiers, uint32_t external);
void quoin_session_char(quoin_session *session, uint32_t character,
                        uint32_t modifiers, uint32_t external);
void quoin_session_update_char(quoin_session *session, uint32_t character,
                               uint32_t modifiers, uint32_t external);

/* One pointer contact at a screen position in guest pixels. `event` is the code
 * quoin_pointer_code returned for "down" / "move" / "up"; zero is refused
 * because a wrong code hands the applet a payload it was not waiting for. */
void quoin_session_contact(quoin_session *session, uint32_t event, int32_t x,
                           int32_t y);
uint32_t quoin_pointer_code(const char *name_utf8);

uint32_t quoin_session_running(quoin_session *session);
/* A copy of the run's terminal error, or an empty string. Free with
 * quoin_string_free. */
char *quoin_session_error(quoin_session *session);

#ifdef __cplusplus
}
#endif

#endif /* QUOIN_BRIDGE_H */
