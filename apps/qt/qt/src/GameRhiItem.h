#pragma once

#include <QImage>
#include <QMutex>
#include <QQuickRhiItem>

#include <atomic>

class GameRhiItemRenderer;

/// The GPU counterpart of GameItem: the same frame delivery and pointer mapping, but the upscale,
/// the enhancement and the colour pass run in one fragment shader on the render thread instead of
/// on the CPU. The run view shows whichever of the two items the processing setting selects.
class GameRhiItem : public QQuickRhiItem {
    Q_OBJECT
    Q_PROPERTY(qreal sourceWidth READ sourceWidth NOTIFY sourceChanged)
    Q_PROPERTY(qreal sourceHeight READ sourceHeight NOTIFY sourceChanged)
    Q_PROPERTY(qreal drawWidth READ drawWidth NOTIFY drawSizeChanged)
    Q_PROPERTY(qreal drawHeight READ drawHeight NOTIFY drawSizeChanged)
    Q_PROPERTY(int rotationDeg READ rotationDeg WRITE setRotationDeg NOTIFY rotationDegChanged)
    Q_PROPERTY(int filterMode READ filterMode WRITE setFilterMode NOTIFY filterModeChanged)
    Q_PROPERTY(int sharpen READ sharpen WRITE setSharpen NOTIFY sharpenChanged)
    Q_PROPERTY(int saturation READ saturation WRITE setSaturation NOTIFY coloursChanged)
    Q_PROPERTY(int contrast READ contrast WRITE setContrast NOTIFY coloursChanged)
    Q_PROPERTY(int gamma READ gamma WRITE setGamma NOTIFY coloursChanged)
    Q_PROPERTY(bool crtFilter READ crtFilter WRITE setCrtFilter NOTIFY crtChanged)
    Q_PROPERTY(int crtStrength READ crtStrength WRITE setCrtStrength NOTIFY crtChanged)
    Q_PROPERTY(bool crtVignette READ crtVignette WRITE setCrtVignette NOTIFY crtChanged)
    /// Set when the shader pipeline could not be built, so the run view can fall back to the CPU
    /// item instead of showing nothing.
    Q_PROPERTY(bool failed READ failed NOTIFY failedChanged)

public:
    explicit GameRhiItem(QQuickItem *parent = nullptr);

    qreal sourceWidth() const;
    qreal sourceHeight() const;
    qreal drawWidth() const;
    qreal drawHeight() const;
    int rotationDeg() const;
    void setRotationDeg(int degrees);
    int filterMode() const;
    void setFilterMode(int mode);
    int sharpen() const;
    void setSharpen(int amount);
    int saturation() const;
    void setSaturation(int percent);
    int contrast() const;
    void setContrast(int percent);
    int gamma() const;
    void setGamma(int percent);
    bool crtFilter() const;
    void setCrtFilter(bool on);
    int crtStrength() const;
    void setCrtStrength(int percent);
    bool crtVignette() const;
    void setCrtVignette(bool on);
    bool failed() const;
    Q_INVOKABLE void markFailed();

    Q_INVOKABLE void setImage(const QImage &image);
    Q_INVOKABLE void clear();
    Q_INVOKABLE QPointF mapToSource(const QPointF &point) const;
    /// GPU frames are not timed per pass; the value is kept so the run view can share one overlay.
    Q_INVOKABLE double enhanceMs() const { return 0.0; }
    /// Frames per second the item actually presented, measured by its renderer.
    Q_INVOKABLE double renderFps() const { return m_renderFps.load(); }
    /// GPU time of the last completed frame, in milliseconds (0 when the backend does not report it).
    Q_INVOKABLE double gpuFrameMs() const { return m_gpuFrameMs.load(); }

signals:
    void sourceChanged();
    void sharpenChanged();
    void coloursChanged();
    void crtChanged();
    void failedChanged();
    void drawSizeChanged();
    void rotationDegChanged();
    void filterModeChanged();

protected:
    QQuickRhiItemRenderer *createRenderer() override;

private:
    friend class GameRhiItemRenderer;
    qreal drawScaleFor(const QImage &image, int rotation) const;
    QImage frame() const;
    int rotation() const;

    mutable QMutex m_mutex;
    QImage m_image;
    int m_rotation = 0;
    int m_filter = 0;
    int m_sharpen = 0;
    int m_saturation = 100;
    int m_contrast = 100;
    int m_gamma = 100;
    bool m_crt = false;
    int m_crtStrength = 50;
    bool m_crtVignette = true;
    bool m_failed = false;
    std::atomic<double> m_renderFps{0.0};
    std::atomic<double> m_gpuFrameMs{0.0};
};
