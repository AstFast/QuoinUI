#include "GameRhiItem.h"

#include <QElapsedTimer>
#include <QFile>
#include <QMutexLocker>
#include <QQuickWindow>
#include <rhi/qrhi.h>
#include <rhi/qshader.h>
#include <QPointer>
#include <QtMath>

#include <cmath>
#include <cstring>

namespace {

QShader loadShader(const QString &path) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    return QShader::fromSerialized(file.readAll());
}

} // namespace

class GameRhiItemRenderer : public QQuickRhiItemRenderer {
public:
    explicit GameRhiItemRenderer(GameRhiItem *owner) : item(owner) {}

    QPointer<GameRhiItem> item;
    void initialize(QRhiCommandBuffer *cb) override;
    void synchronize(QQuickRhiItem *item) override;
    void render(QRhiCommandBuffer *cb) override;

private:
    QRhiTexture *m_texture = nullptr;
    QRhiSampler *m_sampler = nullptr;
    QRhiBuffer *m_uniforms = nullptr;
    QRhiBuffer *m_vertices = nullptr;
    QRhiShaderResourceBindings *m_bindings = nullptr;
    QRhiGraphicsPipeline *m_pipeline = nullptr;

    QImage m_image;
    QSize m_textureSize;
    bool m_imageDirty = true;
    int m_filter = 0;
    int m_sharpen = 0;
    int m_saturation = 100;
    int m_contrast = 100;
    int m_gamma = 100;
    bool m_crt = false;
    int m_crtStrength = 50;
    bool m_crtVignette = true;
    int m_rotation = 0;
    float m_scale = 1.0f;
    // Presented-frame rate: the honest GPU-side number, since a per-pass GPU time needs timestamp
    // queries that QQuickRhiItem does not expose.
    QElapsedTimer m_frameClock;
    int m_frameCount = 0;
};

GameRhiItem::GameRhiItem(QQuickItem *parent) : QQuickRhiItem(parent) {
    setFlag(ItemHasContents, true);
    // The shader draws the frame itself, including the letterboxed area (which it leaves
    // transparent), so no further flipping is wanted from the item.
    setMirrorVertically(false);
    setAlphaBlending(true);
}

QQuickRhiItemRenderer *GameRhiItem::createRenderer() {
    return new GameRhiItemRenderer(this);
}

qreal GameRhiItem::sourceWidth() const {
    QMutexLocker lock(&m_mutex);
    return m_image.width();
}

qreal GameRhiItem::sourceHeight() const {
    QMutexLocker lock(&m_mutex);
    return m_image.height();
}

qreal GameRhiItem::drawScaleFor(const QImage &image, int rotation) const {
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

qreal GameRhiItem::drawWidth() const {
    const QImage image = frame();
    return image.isNull() ? 0.0 : image.width() * drawScaleFor(image, rotation());
}

qreal GameRhiItem::drawHeight() const {
    const QImage image = frame();
    return image.isNull() ? 0.0 : image.height() * drawScaleFor(image, rotation());
}

QImage GameRhiItem::frame() const {
    QMutexLocker lock(&m_mutex);
    return m_image;
}

int GameRhiItem::rotation() const {
    QMutexLocker lock(&m_mutex);
    return m_rotation;
}

QPointF GameRhiItem::mapToSource(const QPointF &point) const {
    const QImage image = frame();
    const int rotationValue = rotation();
    const qreal scale = drawScaleFor(image, rotationValue);
    if (image.isNull() || scale <= 0.0)
        return QPointF(-1, -1);
    const QPointF local(point.x() - width() / 2.0, point.y() - height() / 2.0);
    const qreal radians = qDegreesToRadians(-qreal(rotationValue));
    const qreal c = std::cos(radians);
    const qreal s = std::sin(radians);
    const QPointF unrotated(local.x() * c - local.y() * s, local.x() * s + local.y() * c);
    return QPointF(unrotated.x() / scale + image.width() / 2.0,
                   unrotated.y() / scale + image.height() / 2.0);
}

int GameRhiItem::rotationDeg() const {
    return rotation();
}

void GameRhiItem::setRotationDeg(int degrees) {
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

int GameRhiItem::filterMode() const {
    QMutexLocker lock(&m_mutex);
    return m_filter;
}

void GameRhiItem::setFilterMode(int mode) {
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

int GameRhiItem::sharpen() const {
    QMutexLocker lock(&m_mutex);
    return m_sharpen;
}

void GameRhiItem::setSharpen(int amount) {
    amount = qBound(0, amount, 100);
    {
        QMutexLocker lock(&m_mutex);
        if (m_sharpen == amount)
            return;
        m_sharpen = amount;
    }
    emit sharpenChanged();
    update();
}

int GameRhiItem::saturation() const {
    QMutexLocker lock(&m_mutex);
    return m_saturation;
}

void GameRhiItem::setSaturation(int percent) {
    const int value = qBound(0, percent, 200);
    {
        QMutexLocker lock(&m_mutex);
        if (m_saturation == value)
            return;
        m_saturation = value;
    }
    emit coloursChanged();
    update();
}

int GameRhiItem::contrast() const {
    QMutexLocker lock(&m_mutex);
    return m_contrast;
}

void GameRhiItem::setContrast(int percent) {
    const int value = qBound(50, percent, 150);
    {
        QMutexLocker lock(&m_mutex);
        if (m_contrast == value)
            return;
        m_contrast = value;
    }
    emit coloursChanged();
    update();
}

int GameRhiItem::gamma() const {
    QMutexLocker lock(&m_mutex);
    return m_gamma;
}

void GameRhiItem::setGamma(int percent) {
    const int value = qBound(75, percent, 130);
    {
        QMutexLocker lock(&m_mutex);
        if (m_gamma == value)
            return;
        m_gamma = value;
    }
    emit coloursChanged();
    update();
}

bool GameRhiItem::failed() const {
    QMutexLocker lock(&m_mutex);
    return m_failed;
}

void GameRhiItem::markFailed() {
    {
        QMutexLocker lock(&m_mutex);
        if (m_failed)
            return;
        m_failed = true;
    }
    emit failedChanged();
}

bool GameRhiItem::crtFilter() const {
    QMutexLocker lock(&m_mutex);
    return m_crt;
}

void GameRhiItem::setCrtFilter(bool on) {
    {
        QMutexLocker lock(&m_mutex);
        if (m_crt == on)
            return;
        m_crt = on;
    }
    emit crtChanged();
    update();
}

int GameRhiItem::crtStrength() const {
    QMutexLocker lock(&m_mutex);
    return m_crtStrength;
}

void GameRhiItem::setCrtStrength(int percent) {
    const int value = qBound(0, percent, 100);
    {
        QMutexLocker lock(&m_mutex);
        if (m_crtStrength == value)
            return;
        m_crtStrength = value;
    }
    emit crtChanged();
    update();
}

bool GameRhiItem::crtVignette() const {
    QMutexLocker lock(&m_mutex);
    return m_crtVignette;
}

void GameRhiItem::setCrtVignette(bool on) {
    {
        QMutexLocker lock(&m_mutex);
        if (m_crtVignette == on)
            return;
        m_crtVignette = on;
    }
    emit crtChanged();
    update();
}

void GameRhiItem::setImage(const QImage &image) {
    {
        QMutexLocker lock(&m_mutex);
        if (!image.isNull() && image.cacheKey() == m_image.cacheKey() && !m_image.isNull())
            return;
        m_image = image.format() == QImage::Format_RGBA8888
                      ? image
                      : image.convertToFormat(QImage::Format_RGBA8888);
    }
    emit sourceChanged();
    emit drawSizeChanged();
    update();
}

void GameRhiItem::clear() {
    {
        QMutexLocker lock(&m_mutex);
        m_image = QImage();
    }
    emit sourceChanged();
    emit drawSizeChanged();
    update();
}

void GameRhiItemRenderer::initialize(QRhiCommandBuffer *) {
    QRhi *r = rhi();
    if (!r || m_pipeline)
        return;

    m_texture = r->newTexture(QRhiTexture::RGBA8, QSize(1, 1));
    m_texture->create();
    m_sampler = r->newSampler(QRhiSampler::Linear, QRhiSampler::Linear, QRhiSampler::None,
                              QRhiSampler::ClampToEdge, QRhiSampler::ClampToEdge);
    m_sampler->create();
    m_uniforms = r->newBuffer(QRhiBuffer::Dynamic, QRhiBuffer::UniformBuffer, 64);
    m_uniforms->create();
    // Four vertices: position in clip space and the texture coordinate. The quad is rebuilt each
    // frame from the integer scale and the rotation, so the letterbox is never shaded.
    m_vertices = r->newBuffer(QRhiBuffer::Dynamic, QRhiBuffer::VertexBuffer, 4 * 4 * sizeof(float));
    m_vertices->create();
    m_bindings = r->newShaderResourceBindings();
    m_bindings->setBindings({
        QRhiShaderResourceBinding::uniformBuffer(
            0, QRhiShaderResourceBinding::VertexStage | QRhiShaderResourceBinding::FragmentStage,
            m_uniforms),
        QRhiShaderResourceBinding::sampledTexture(1, QRhiShaderResourceBinding::FragmentStage,
                                                  m_texture, m_sampler),
    });
    m_bindings->create();

    const QShader vertex = loadShader(QStringLiteral(":/shaders/game.vert.qsb"));
    const QShader fragment = loadShader(QStringLiteral(":/shaders/game.frag.qsb"));
    if (!vertex.isValid() || !fragment.isValid()) {
        if (item)
            QMetaObject::invokeMethod(item, "markFailed", Qt::QueuedConnection);
        return;
    }
    m_pipeline = r->newGraphicsPipeline();
    m_pipeline->setShaderStages({
        {QRhiShaderStage::Vertex, vertex},
        {QRhiShaderStage::Fragment, fragment},
    });
    QRhiVertexInputLayout layout;
    layout.setBindings({QRhiVertexInputBinding(4 * sizeof(float))});
    layout.setAttributes({
        QRhiVertexInputAttribute(0, 0, QRhiVertexInputAttribute::Float2, 0),
        QRhiVertexInputAttribute(0, 1, QRhiVertexInputAttribute::Float2, 2 * sizeof(float)),
    });
    m_pipeline->setVertexInputLayout(layout);
    m_pipeline->setTopology(QRhiGraphicsPipeline::TriangleStrip);
    m_pipeline->setShaderResourceBindings(m_bindings);
    m_pipeline->setRenderPassDescriptor(renderTarget()->renderPassDescriptor());
    m_pipeline->setDepthTest(false);
    m_pipeline->setDepthWrite(false);
    m_pipeline->setCullMode(QRhiGraphicsPipeline::None);
    QRhiGraphicsPipeline::TargetBlend blend;
    blend.enable = true;
    blend.srcColor = QRhiGraphicsPipeline::SrcAlpha;
    blend.dstColor = QRhiGraphicsPipeline::OneMinusSrcAlpha;
    m_pipeline->setTargetBlends({blend});
    if (!m_pipeline->create()) {
        delete m_pipeline;
        m_pipeline = nullptr;
        if (item)
            QMetaObject::invokeMethod(item, "markFailed", Qt::QueuedConnection);
    }
}

void GameRhiItemRenderer::synchronize(QQuickRhiItem *item) {
    auto *game = static_cast<GameRhiItem *>(item);
    this->item = game;
    const QImage image = game->frame();
    if (image.cacheKey() != m_image.cacheKey()) {
        m_image = image;
        m_imageDirty = true;
    }
    int filter = 0, sharpen = 0, saturation = 100, contrast = 100, gamma = 100, rotation = 0;
    {
        QMutexLocker lock(&game->m_mutex);
        filter = game->m_filter;
        sharpen = game->m_sharpen;
        saturation = game->m_saturation;
        contrast = game->m_contrast;
        gamma = game->m_gamma;
        rotation = game->m_rotation;
    }
    m_filter = filter;
    m_sharpen = sharpen;
    m_saturation = saturation;
    m_contrast = contrast;
    m_gamma = gamma;
    m_crt = game->crtFilter();
    m_crtStrength = game->crtStrength();
    m_crtVignette = game->crtVignette();
    m_rotation = rotation;
}

void GameRhiItemRenderer::render(QRhiCommandBuffer *cb) {
    QRhi *r = rhi();
    if (!r || !m_pipeline)
        return;

    const QSize targetSize = colorTexture()->pixelSize();
    if (targetSize.isEmpty()) {
        cb->beginPass(renderTarget(), QColor(0, 0, 0, 0), {1.0f, 0});
        cb->endPass();
        return;
    }

    QRhiResourceUpdateBatch *updates = r->nextResourceUpdateBatch();
    if (!m_image.isNull()) {
        if (m_textureSize != m_image.size()) {
            m_texture->setPixelSize(m_image.size());
            m_texture->create();
            m_textureSize = m_image.size();
            m_imageDirty = true;
        }
        if (m_imageDirty) {
            updates->uploadTexture(m_texture, m_image);
            m_imageDirty = false;
        }
    }

    // The same integer device scale the pointer mapping uses: an integral number of device pixels
    // per guest pixel, so the frame lands on whole pixels.
    float scale = 1.0f;
    if (!m_image.isNull()) {
        const bool quarterTurn = m_rotation == 90 || m_rotation == 270;
        const int sourceW = quarterTurn ? m_image.height() : m_image.width();
        const int sourceH = quarterTurn ? m_image.width() : m_image.height();
        const float fit = std::min(float(targetSize.width()) / float(sourceW),
                                   float(targetSize.height()) / float(sourceH));
        scale = std::max(1.0f, std::floor(fit));
    }

    // The quad covers exactly the frame: rotate its corners in item space, then convert to clip
    // space (item y points down, clip y points up).
    struct Vertex {
        float x, y, u, v;
    } vertices[4];
    const float halfW = float(m_image.width()) * scale * 0.5f;
    const float halfH = float(m_image.height()) * scale * 0.5f;
    const float angle = float(qDegreesToRadians(qreal(m_rotation)));
    const float cosAngle = std::cos(angle);
    const float sinAngle = std::sin(angle);
    const auto corner = [&](float x, float y, float u, float v, int index) {
        const float rx = x * cosAngle - y * sinAngle;
        const float ry = x * sinAngle + y * cosAngle;
        vertices[index] = {rx / (targetSize.width() * 0.5f),
                           -ry / (targetSize.height() * 0.5f), u, v};
    };
    corner(-halfW, -halfH, 0.0f, 0.0f, 0);
    corner(halfW, -halfH, 1.0f, 0.0f, 1);
    corner(-halfW, halfH, 0.0f, 1.0f, 2);
    corner(halfW, halfH, 1.0f, 1.0f, 3);
    updates->updateDynamicBuffer(m_vertices, 0, sizeof(vertices), vertices);

    struct {
        float frame[4];
        float target[4];
        float colour[4];
        float crt[4];
    } uniforms = {
        {float(m_image.width()), float(m_image.height()), scale,
         float(qDegreesToRadians(qreal(m_rotation)))},
        {float(targetSize.width()), float(targetSize.height()),
         float(qBound(0, m_sharpen, 100)) / 100.0f * 0.9f, float(m_filter)},
        {m_saturation / 100.0f, m_contrast / 100.0f, m_gamma / 100.0f, 0.0f},
        {m_crt ? m_crtStrength / 100.0f * 0.45f : 0.0f,
         (m_crt && m_crtVignette) ? 0.55f : 0.0f, 0.0f, 0.0f},
    };
    updates->updateDynamicBuffer(m_uniforms, 0, sizeof(uniforms), &uniforms);
    cb->resourceUpdate(updates);

    cb->beginPass(renderTarget(), QColor(0, 0, 0, 0), {1.0f, 0});
    cb->setGraphicsPipeline(m_pipeline);
    cb->setViewport(QRhiViewport(0, 0, float(targetSize.width()), float(targetSize.height())));
    cb->setShaderResources(m_bindings);
    const QRhiCommandBuffer::VertexInput input(m_vertices, 0);
    cb->setVertexInput(0, 1, &input);
    cb->draw(4);
    cb->endPass();

    const double gpuSeconds = cb->lastCompletedGpuTime();
    if (gpuSeconds > 0.0 && item) {
        const double ms = gpuSeconds * 1000.0;
        const double previous = item->m_gpuFrameMs.load();
        item->m_gpuFrameMs.store(previous <= 0.0 ? ms : previous * 0.9 + ms * 0.1);
    }
    if (!m_frameClock.isValid())
        m_frameClock.start();
    ++m_frameCount;
    const qint64 elapsed = m_frameClock.elapsed();
    if (elapsed >= 1000) {
        const double fps = m_frameCount * 1000.0 / double(elapsed);
        if (item)
            item->m_renderFps.store(fps);
        m_frameClock.restart();
        m_frameCount = 0;
    }
}
