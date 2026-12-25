#include "GameItem.h"

#include <QElapsedTimer>
#include <QFile>
#include <QMutexLocker>
#include <QQuickWindow>
#include <QSGSimpleTextureNode>
#include <QSGTransformNode>
#include <QTransform>
#include <QtMath>

#include <algorithm>
#include <array>
#include <cstring>
#include <vector>
#include <cmath>

GameItem::GameItem(QQuickItem *parent) : QQuickItem(parent) {
    setFlag(ItemHasContents, true);
}

qreal GameItem::sourceWidth() const {
    QMutexLocker lock(&m_mutex);
    return m_image.width();
}

qreal GameItem::sourceHeight() const {
    QMutexLocker lock(&m_mutex);
    return m_image.height();
}

// Integer scaling is the point, and it has to be integer in *device* pixels: at 125% a logical 2x is a
// physical 2.5x and the nearest filter starts repeating rows unevenly. The node takes logical units, so
// the integer physical factor is divided back by the device ratio. One function because the painter and
// the pointer mapping must use the same number.
qreal GameItem::drawScaleFor(const QImage &image, int rotation) const {
    if (image.isNull() || image.width() <= 0 || image.height() <= 0)
        return 0.0;
    const bool quarterTurn = rotation == 90 || rotation == 270;
    const qreal sourceW = quarterTurn ? image.height() : image.width();
    const qreal sourceH = quarterTurn ? image.width() : image.height();
    if (sourceW <= 0 || sourceH <= 0)
        return 0.0;
    const qreal dpr = window() ? window()->effectiveDevicePixelRatio() : 1.0;
    const qreal physicalFit = std::min(width() * dpr / sourceW, height() * dpr / sourceH);
    const int integer = static_cast<int>(std::floor(physicalFit));
    return integer >= 1 ? integer / dpr : std::min(width() / sourceW, height() / sourceH);
}

qreal GameItem::drawScale() const {
    QImage image;
    int rotation = 0;
    {
        QMutexLocker lock(&m_mutex);
        image = m_image;
        rotation = m_rotation;
    }
    return drawScaleFor(image, rotation);
}

qreal GameItem::drawWidth() const {
    QImage image;
    int rotation = 0;
    {
        QMutexLocker lock(&m_mutex);
        image = m_image;
        rotation = m_rotation;
    }
    return image.width() * drawScaleFor(image, rotation);
}

qreal GameItem::drawHeight() const {
    QImage image;
    int rotation = 0;
    {
        QMutexLocker lock(&m_mutex);
        image = m_image;
        rotation = m_rotation;
    }
    return image.height() * drawScaleFor(image, rotation);
}

QPointF GameItem::mapToSource(const QPointF &point) const {
    QImage image;
    int rotation = 0;
    {
        QMutexLocker lock(&m_mutex);
        image = m_image;
        rotation = m_rotation;
    }
    const qreal scale = drawScale();
    if (image.isNull() || scale <= 0.0)
        return QPointF(-1, -1);
    // The node draws the frame centred, scaled, then rotated; this is that transform read backwards.
    const QPointF local(point.x() - width() / 2.0, point.y() - height() / 2.0);
    const qreal radians = qDegreesToRadians(-qreal(rotation));
    const qreal c = std::cos(radians);
    const qreal s = std::sin(radians);
    const QPointF unrotated(local.x() * c - local.y() * s, local.x() * s + local.y() * c);
    return QPointF(unrotated.x() / scale + image.width() / 2.0,
                   unrotated.y() / scale + image.height() / 2.0);
}

int GameItem::rotationDeg() const {
    QMutexLocker lock(&m_mutex);
    return m_rotation;
}

int GameItem::filterMode() const {
    QMutexLocker lock(&m_mutex);
    return m_filter;
}

void GameItem::setFilterMode(int mode) {
    mode = qBound(0, mode, 3);
    {
        QMutexLocker lock(&m_mutex);
        if (m_filter == mode)
            return;
        m_filter = mode;
    }
    emit filterModeChanged();
    update();
}

void GameItem::setRotationDeg(int degrees) {
    degrees = ((degrees % 360) + 360) % 360;
    {
        QMutexLocker lock(&m_mutex);
        if (m_rotation == degrees)
            return;
        m_rotation = degrees;
    }
    emit rotationDegChanged();
    update();
}

int GameItem::sharpen() const {
    QMutexLocker lock(&m_mutex);
    return m_sharpen;
}

void GameItem::setSharpen(int amount) {
    const int clamped = qBound(0, amount, 100);
    {
        QMutexLocker lock(&m_mutex);
        if (m_sharpen == clamped)
            return;
        m_sharpen = clamped;
    }
    emit sharpenChanged();
    update();
}

double GameItem::enhanceMs() const {
    QMutexLocker lock(&m_mutex);
    return m_enhanceMs;
}

int GameItem::saturation() const {
    QMutexLocker lock(&m_mutex);
    return m_saturation;
}

void GameItem::setSaturation(int percent) {
    const int clamped = qBound(0, percent, 200);
    {
        QMutexLocker lock(&m_mutex);
        if (m_saturation == clamped)
            return;
        m_saturation = clamped;
    }
    emit coloursChanged();
    update();
}

int GameItem::contrast() const {
    QMutexLocker lock(&m_mutex);
    return m_contrast;
}

void GameItem::setContrast(int percent) {
    const int clamped = qBound(50, percent, 150);
    {
        QMutexLocker lock(&m_mutex);
        if (m_contrast == clamped)
            return;
        m_contrast = clamped;
    }
    emit coloursChanged();
    update();
}

int GameItem::gamma() const {
    QMutexLocker lock(&m_mutex);
    return m_gamma;
}

void GameItem::setGamma(int percent) {
    const int clamped = qBound(75, percent, 130);
    {
        QMutexLocker lock(&m_mutex);
        if (m_gamma == clamped)
            return;
        m_gamma = clamped;
    }
    emit coloursChanged();
    update();
}

QImage GameItem::adjusted(const QImage &source, int saturation, int contrast, int gamma) const {
    if (source.isNull() || (saturation == 100 && contrast == 100 && gamma == 100))
        return source;
    QImage image = source.convertToFormat(QImage::Format_ARGB32);
    const qreal sat = saturation / 100.0;
    const qreal con = contrast / 100.0;
    const qreal gam = gamma / 100.0;
    // Contrast and gamma are per-channel and monotonic, so one table serves both; saturation mixes
    // toward luma first, which cannot be a table because it needs all three channels at once.
    quint8 table[256];
    for (int v = 0; v < 256; ++v) {
        qreal value = (v - 128.0) * con + 128.0;
        value = qBound(0.0, value, 255.0) / 255.0;
        value = std::pow(value, 1.0 / gam);
        table[v] = static_cast<quint8>(qBound(0, qRound(value * 255.0), 255));
    }
    for (int y = 0; y < image.height(); ++y) {
        QRgb *row = reinterpret_cast<QRgb *>(image.scanLine(y));
        for (int x = 0; x < image.width(); ++x) {
            const QRgb pixel = row[x];
            if (saturation == 100) {
                // No luma mix: contrast and gamma are per-channel tables.
                row[x] = qRgba(table[qRed(pixel)], table[qGreen(pixel)], table[qBlue(pixel)],
                               qAlpha(pixel));
                continue;
            }
            qreal red = qRed(pixel);
            qreal green = qGreen(pixel);
            qreal blue = qBlue(pixel);
            const qreal luma = 0.299 * red + 0.587 * green + 0.114 * blue;
            red = qBound(0.0, luma + (red - luma) * sat, 255.0);
            green = qBound(0.0, luma + (green - luma) * sat, 255.0);
            blue = qBound(0.0, luma + (blue - luma) * sat, 255.0);
            row[x] = qRgba(table[qRound(red)], table[qRound(green)], table[qRound(blue)],
                           qAlpha(pixel));
        }
    }
    return image;
}

namespace {

// Catmull-Rom weights for the four taps around one axis.
void cubic_weights(double f, double w[4]) {
    const double f2 = f * f;
    const double f3 = f2 * f;
    w[0] = -0.5 * f3 + f2 - 0.5 * f;
    w[1] = 1.5 * f3 - 2.5 * f2 + 1.0;
    w[2] = -1.5 * f3 + 2.0 * f2 + 0.5 * f;
    w[3] = 0.5 * f3 - 0.5 * f2;
}

} // namespace

QImage GameItem::enhanced(const QImage &source, int amount, int scale) const {
    if (source.isNull())
        return source;
    const QImage image = source.convertToFormat(QImage::Format_ARGB32);
    const int w = image.width();
    const int h = image.height();
    if (w < 3 || h < 3)
        return image;

    // A one-pixel replicated border lets the inner loops index without clamping: the borders are
    // the only place where a tap can fall outside the guest's frame.
    const int padW = w + 2;
    std::vector<QRgb> padded(size_t(padW) * (h + 2));
    for (int y = 0; y < h + 2; ++y) {
        const QRgb *line =
            reinterpret_cast<const QRgb *>(image.constScanLine(qBound(0, y - 1, h - 1)));
        QRgb *dst = padded.data() + size_t(y) * padW;
        dst[0] = line[0];
        memcpy(dst + 1, line, size_t(w) * sizeof(QRgb));
        dst[w + 1] = line[w - 1];
    }
    const auto at = [&](int x, int y) { return padded[size_t(y + 1) * padW + size_t(x + 1)]; };

    // A 2x copy costs four times the source pixels, and at the largest BREW frame (480x320) that
    // would not leave the frame budget alone. Above roughly 120k source pixels the pass sharpens at
    // native size and lets the tube enlarge it; below that the extra doubled detail is affordable.
    constexpr int kUpscaleBudget = 120000;
    const bool knownSlow = m_slowUpscaleSize == image.size();
    const int factor = (scale >= 2 && w * h <= kUpscaleBudget && !knownSlow) ? 2 : 1;
    const int wideW = w * factor;
    const int wideH = h * factor;
    QImage wide = factor == 1 ? image : QImage(wideW, wideH, QImage::Format_ARGB32);

    if (m_weightsWidth != wideW || m_weightsHeight != wideH || m_weightsFactor != factor) {
        m_xWeights.resize(wideW);
        m_xBase.resize(wideW);
        m_xFrac.resize(wideW);
        for (int x = 0; x < wideW; ++x) {
            const float sx = (x + 0.5f) / float(factor) - 0.5f;
            const int base = int(std::floor(sx));
            m_xBase[x] = base;
            m_xFrac[x] = sx - base;
            double weights[4];
            cubic_weights(sx - base, weights);
            for (int i = 0; i < 4; ++i)
                m_xWeights[x][i] = float(weights[i]);
        }
        m_yWeights.resize(wideH);
        m_yBase.resize(wideH);
        m_yFrac.resize(wideH);
        for (int y = 0; y < wideH; ++y) {
            const float sy = (y + 0.5f) / float(factor) - 0.5f;
            const int base = int(std::floor(sy));
            m_yBase[y] = base;
            m_yFrac[y] = sy - base;
            double weights[4];
            cubic_weights(sy - base, weights);
            for (int i = 0; i < 4; ++i)
                m_yWeights[y][i] = float(weights[i]);
        }
        m_weightsWidth = wideW;
        m_weightsHeight = wideH;
        m_weightsFactor = factor;
    }

    for (int y = 0; factor > 1 && y < wideH; ++y) {
        const int by = m_yBase[y];
        const float *wy = m_yWeights[y].data();
        QRgb *row = reinterpret_cast<QRgb *>(wide.scanLine(y));
        for (int x = 0; x < wideW; ++x) {
            const int bx = m_xBase[x];
            const float *wx = m_xWeights[x].data();
            float red = 0, green = 0, blue = 0;
            for (int j = 0; j < 4; ++j) {
                const float v = wy[j];
                for (int i = 0; i < 4; ++i) {
                    const QRgb pixel = at(bx + i - 1, by + j - 1);
                    const float weight = wx[i] * v;
                    red += weight * qRed(pixel);
                    green += weight * qGreen(pixel);
                    blue += weight * qBlue(pixel);
                }
            }

            // A pixel on an edge should take its colour from along the edge. When one diagonal of
            // the cell is clearly cleaner, the bicubic result is mixed toward a sample taken along
            // that diagonal.
            const QRgb p00 = at(bx, by);
            const QRgb p10 = at(bx + 1, by);
            const QRgb p01 = at(bx, by + 1);
            const QRgb p11 = at(bx + 1, by + 1);
            const int main = std::abs(qRed(p00) - qRed(p11)) + std::abs(qGreen(p00) - qGreen(p11))
                             + std::abs(qBlue(p00) - qBlue(p11));
            const int anti = std::abs(qRed(p10) - qRed(p01)) + std::abs(qGreen(p10) - qGreen(p01))
                             + std::abs(qBlue(p10) - qBlue(p01));
            if (main + anti > 2) {
                const float along = std::abs(main - anti) / float(main + anti);
                const float mix = std::min(0.7f, along * 1.4f);
                float dr, dg, db;
                if (main < anti) {
                    const float t = (m_xFrac[x] + m_yFrac[y]) * 0.5f;
                    dr = (1.0f - t) * qRed(p00) + t * qRed(p11);
                    dg = (1.0f - t) * qGreen(p00) + t * qGreen(p11);
                    db = (1.0f - t) * qBlue(p00) + t * qBlue(p11);
                } else {
                    const float t = (m_xFrac[x] + (1.0f - m_yFrac[y])) * 0.5f;
                    dr = (1.0f - t) * qRed(p10) + t * qRed(p01);
                    dg = (1.0f - t) * qGreen(p10) + t * qGreen(p01);
                    db = (1.0f - t) * qBlue(p10) + t * qBlue(p01);
                }
                red = red * (1.0f - mix) + dr * mix;
                green = green * (1.0f - mix) + dg * mix;
                blue = blue * (1.0f - mix) + db * mix;
            }
            row[x] = qRgba(qBound(0, qRound(red), 255), qBound(0, qRound(green), 255),
                           qBound(0, qRound(blue), 255), 255);
        }
    }

    if (amount <= 0)
        return wide;

    // Contrast-adaptive sharpening, on luma only: one channel of work instead of three, and the
    // clamped local-contrast term keeps flat areas flat.
    const int strength = qBound(0, amount, 100) * 3 / 100;
    if (strength == 0)
        return wide;
    QImage out(wide.size(), wide.format());
    for (int y = 0; y < wideH; ++y) {
        const QRgb *above = reinterpret_cast<const QRgb *>(wide.constScanLine(y > 0 ? y - 1 : 0));
        const QRgb *row = reinterpret_cast<const QRgb *>(wide.constScanLine(y));
        const QRgb *below =
            reinterpret_cast<const QRgb *>(wide.constScanLine(y + 1 < wideH ? y + 1 : wideH - 1));
        QRgb *dst = reinterpret_cast<QRgb *>(out.scanLine(y));
        for (int x = 0; x < wideW; ++x) {
            const int left = x > 0 ? x - 1 : 0;
            const int right = x + 1 < wideW ? x + 1 : wideW - 1;
            const QRgb c = row[x];
            const QRgb l = row[left];
            const QRgb r = row[right];
            const QRgb u = above[x];
            const QRgb d = below[x];
            const int lum = (qRed(c) * 77 + qGreen(c) * 150 + qBlue(c) * 29) >> 8;
            const int lumL = (qRed(l) * 77 + qGreen(l) * 150 + qBlue(l) * 29) >> 8;
            const int lumR = (qRed(r) * 77 + qGreen(r) * 150 + qBlue(r) * 29) >> 8;
            const int lumU = (qRed(u) * 77 + qGreen(u) * 150 + qBlue(u) * 29) >> 8;
            const int lumD = (qRed(d) * 77 + qGreen(d) * 150 + qBlue(d) * 29) >> 8;
            int lo = lum, hi = lum;
            lo = std::min({lo, lumL, lumR, lumU, lumD});
            hi = std::max({hi, lumL, lumR, lumU, lumD});
            const int blur = (lumL + lumR + lumU + lumD) / 4;
            const int sharpened = qBound(lo, lum + (lum - blur) * strength / 2, hi);
            const int delta = sharpened - lum;
            dst[x] = qRgba(qBound(0, qRed(c) + delta, 255), qBound(0, qGreen(c) + delta, 255),
                           qBound(0, qBlue(c) + delta, 255), 255);
        }
    }
    return out;
}

QImage GameItem::pixelArt(const QImage &source, int scale) const {
    if (source.isNull() || scale < 2)
        return source;
    const QImage image = source.convertToFormat(QImage::Format_ARGB32);
    const int w = image.width();
    const int h = image.height();
    if (w < 2 || h < 2)
        return image;
    QImage out(w * scale, h * scale, QImage::Format_ARGB32);
    const auto at = [&](int x, int y) {
        return reinterpret_cast<const QRgb *>(image.constScanLine(qBound(0, y, h - 1)))
            [qBound(0, x, w - 1)];
    };
    for (int y = 0; y < h; ++y) {
        for (int x = 0; x < w; ++x) {
            const QRgb c = at(x, y);
            const QRgb l = at(x - 1, y);
            const QRgb r = at(x + 1, y);
            const QRgb u = at(x, y - 1);
            const QRgb d = at(x, y + 1);
            // Scale2x: a corner takes its neighbour only when two edges meet there. The same rule
            // is applied to whichever quarter of the enlarged block a destination pixel falls in.
            const QRgb tl = (l == u && l != d && u != r) ? l : c;
            const QRgb tr = (u == r && u != l && r != d) ? r : c;
            const QRgb bl = (d == l && d != r && l != u) ? l : c;
            const QRgb br = (d == r && d != u && r != l) ? r : c;
            for (int dy = 0; dy < scale; ++dy) {
                QRgb *row = reinterpret_cast<QRgb *>(out.scanLine(y * scale + dy));
                const bool lower = dy * 2 >= scale;
                for (int dx = 0; dx < scale; ++dx) {
                    const bool right = dx * 2 >= scale;
                    row[x * scale + dx] = lower ? (right ? br : bl) : (right ? tr : tl);
                }
            }
        }
    }
    return out;
}

void GameItem::clear() {
    setImage(QImage());
}

void GameItem::setImage(const QImage &image) {
    {
        QMutexLocker lock(&m_mutex);
        // A repeated frame (the guest repainting the same picture) needs no new node and no second
        // enhancement pass.
        if (!image.isNull() && !m_image.isNull() && image.cacheKey() == m_image.cacheKey())
            return;
        m_image = image;
    }
    emit sourceChanged();
    update();
}

QSGNode *GameItem::updatePaintNode(QSGNode *oldNode, UpdatePaintNodeData *) {
    QImage image;
    int rotation = 0;
    int filter = 0;
    int sharpen = 0;
    int saturation = 100;
    int contrast = 100;
    int gamma = 100;
    {
        QMutexLocker lock(&m_mutex);
        image = m_image;
        rotation = m_rotation;
        filter = m_filter;
        sharpen = m_sharpen;
        saturation = m_saturation;
        contrast = m_contrast;
        gamma = m_gamma;
    }
    if (image.isNull() || !window()) {
        // The node is deleted here and not left to the scene graph. `clear()` is called while the run
        // view is about to be shown or hidden, and a node retired in that window can stay in the tree
        // with the picture it was last given — which is exactly "the game I closed is still on screen,
        // under the next one's title". Deleting it is what takes the pixels off the screen.
        delete oldNode;
        return nullptr;
    }

    // The node tree outlives a frame: a session repaints up to sixty times a second, and rebuilding the
    // transform and the texture node on every one of them allocated two objects per frame for nothing.
    auto *transform = static_cast<QSGTransformNode *>(oldNode);
    if (!transform) {
        transform = new QSGTransformNode;
        auto *fresh = new QSGSimpleTextureNode;
        fresh->setOwnsTexture(true);
        transform->appendChildNode(fresh);
    }
    auto *node = static_cast<QSGSimpleTextureNode *>(transform->firstChild());

    // The two enhancement passes happen on this thread's copy of the frame, before the upload. The
    // guest's picture is at most 480x320, so the cost is bounded by a small image rather than by the
    // window size. Scale2x needs the factor the guest frame will be drawn at, which is why the pass
    // runs after the scale is known and the node is then drawn at that same size.
    QElapsedTimer timer;
    timer.start();
    image = adjusted(image, saturation, contrast, gamma);
    const QSize sourceSize = image.size();
    const qreal scale = drawScaleFor(image, rotation);
    if (scale <= 0.0) {
        delete transform;
        return nullptr;
    }
    // The scale is in logical units; the pass works in device pixels, and on a 125% display the
    // logical factor is fractional (1.6 for the same 2 physical pixels per guest pixel).
    const int physicalScale =
        std::max(1, int(std::lround(scale * (window() ? window()->effectiveDevicePixelRatio()
                                                      : 1.0))));
    if (filter == 2)
        image = enhanced(image, sharpen, physicalScale);
    else if (filter == 3)
        image = pixelArt(image, physicalScale);
    double measured = 0.0;
    if (filter >= 2) {
        const double elapsed = timer.nsecsElapsed() / 1e6;
        QMutexLocker lock(&m_mutex);
        m_enhanceMs = m_enhanceMs <= 0.0 ? elapsed : m_enhanceMs * 0.9 + elapsed * 0.1;
        measured = m_enhanceMs;
    }
    // If the doubled pass cannot hold a 60 Hz budget for this frame size, that size keeps the
    // cheap native pass from then on instead of stuttering every frame.
    if (filter == 2 && measured > 8.0 && sourceSize.width() * sourceSize.height() > 40000) {
        m_slowUpscaleSize = sourceSize;
    } else if (m_slowUpscaleSize.isValid() && m_slowUpscaleSize != sourceSize) {
        // A different guest screen gets a fresh measurement.
        m_slowUpscaleSize = QSize();
    }

    QSGTexture *texture =
        window()->createTextureFromImage(image, QQuickWindow::TextureIsOpaque);
    if (!texture) {
        delete transform;
        return nullptr;
    }
    // Pixel art is enlarged by the pass above, so the tube itself must not smooth it again.
    texture->setFiltering(filter == 0 || filter == 3 ? QSGTexture::Nearest : QSGTexture::Linear);
    texture->setMipmapFiltering(QSGTexture::None);

    QTransform matrix;
    matrix.translate(width() / 2.0, height() / 2.0);
    matrix.rotate(rotation);
    transform->setMatrix(matrix);

    // `setOwnsTexture` is what retires the previous frame's texture here: the node deletes the one it
    // was holding when the new one lands.
    node->setTexture(texture);
    const qreal drawW = sourceSize.width() * scale;
    const qreal drawH = sourceSize.height() * scale;
    node->setRect(QRectF(-drawW / 2.0, -drawH / 2.0, drawW, drawH));
    return transform;
}

void GameItem::geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) {
    QQuickItem::geometryChange(newGeometry, oldGeometry);
    update();
}