#pragma once

#include <QImage>
#include <QMutex>
#include <QQuickItem>

#include <array>
#include <vector>

class GameItem : public QQuickItem {
    Q_OBJECT
    Q_PROPERTY(qreal sourceWidth READ sourceWidth NOTIFY sourceChanged)
    Q_PROPERTY(qreal sourceHeight READ sourceHeight NOTIFY sourceChanged)
    Q_PROPERTY(qreal drawWidth READ drawWidth NOTIFY drawSizeChanged)
    Q_PROPERTY(qreal drawHeight READ drawHeight NOTIFY drawSizeChanged)
    Q_PROPERTY(int rotationDeg READ rotationDeg WRITE setRotationDeg NOTIFY rotationDegChanged)
    Q_PROPERTY(int filterMode READ filterMode WRITE setFilterMode NOTIFY filterModeChanged)
    // 0..100: how much local contrast the enhanced mode adds before the upscale.
    Q_PROPERTY(int sharpen READ sharpen WRITE setSharpen NOTIFY sharpenChanged)
    // Colour, in percent: 100 leaves the game's picture alone.
    Q_PROPERTY(int saturation READ saturation WRITE setSaturation NOTIFY coloursChanged)
    Q_PROPERTY(int contrast READ contrast WRITE setContrast NOTIFY coloursChanged)
    Q_PROPERTY(int gamma READ gamma WRITE setGamma NOTIFY coloursChanged)

public:
    explicit GameItem(QQuickItem *parent = nullptr);

    qreal sourceWidth() const;
    qreal sourceHeight() const;
    // The size the frame is drawn at, in this item's coordinates: the source scaled by the integer
    // factor the painting code picks. A pointer has to be mapped through the same factor.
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
    /// Milliseconds the last frames' enhancement passes took (smoothed). Polled by the run view.
    Q_INVOKABLE double enhanceMs() const;

    Q_INVOKABLE void setImage(const QImage &image);
    /// Drop the frame entirely: a new session must not start behind the last one's picture.
    Q_INVOKABLE void clear();
    // A point in this item's coordinates -> the guest pixel under it. The inverse of what the node
    // draws, kept next door to it so the two cannot disagree about the scale or the rotation.
    Q_INVOKABLE QPointF mapToSource(const QPointF &point) const;

signals:
    void sourceChanged();
    void sharpenChanged();
    void coloursChanged();
    void drawSizeChanged();
    void rotationDegChanged();
    void filterModeChanged();

protected:
    QSGNode *updatePaintNode(QSGNode *oldNode, UpdatePaintNodeData *data) override;
    void geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) override;

private:
    /// A 3x3 unsharp pass at the game's own resolution: the picture is sharpened before it is
    /// enlarged, which is the only place a host-side filter can help without touching the guest.
    QImage enhanced(const QImage &source, int amount, int scale) const;
    /// Saturation, contrast and gamma over the same pixels: a per-channel LUT after a luma mix, so
    /// the cost is two passes over a small frame and nothing when all three are neutral.
    QImage adjusted(const QImage &source, int saturation, int contrast, int gamma) const;
    /// Scale2x: each source pixel becomes a 2x2 block whose corners follow the neighbours.
    QImage pixelArt(const QImage &source, int scale) const;
    qreal drawScale() const;
    qreal drawScaleFor(const QImage &image, int rotation) const;

    // The cubic weight tables depend only on the frame size and the upscale factor, so they are
    // rebuilt when either changes instead of on every frame.
    mutable int m_weightsWidth = -1;
    mutable int m_weightsHeight = -1;
    mutable int m_weightsFactor = 0;
    // The frame size whose 2x upscale measured too slow; that size keeps the cheap path until the
    // guest screen changes.
    mutable QSize m_slowUpscaleSize;
    mutable std::vector<std::array<float, 4>> m_xWeights;
    mutable std::vector<std::array<float, 4>> m_yWeights;
    mutable std::vector<int> m_xBase;
    mutable std::vector<int> m_yBase;
    mutable std::vector<float> m_xFrac;
    mutable std::vector<float> m_yFrac;

    mutable QMutex m_mutex;
    QImage m_image;
    int m_rotation = 0;
    int m_filter = 0;
    double m_enhanceMs = 0.0;
    int m_sharpen = 0;
    int m_saturation = 100;
    int m_contrast = 100;
    int m_gamma = 100;
};