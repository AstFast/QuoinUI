#version 440

layout(location = 0) in vec2 vUv;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    // x = frame width, y = frame height (z/w are unused now that the quad is built on the CPU)
    vec4 frame;
    // x = target width, y = target height, z = sharpen (0..1), w = filter mode (0..3)
    vec4 target;
    // x = saturation, y = contrast, z = gamma (1.0 = neutral), w unused
    vec4 colour;
    // x = scanline strength (0..1), y = vignette strength (0..1), z/w unused
    vec4 crt;
};

layout(binding = 1) uniform sampler2D tex;

vec3 sampleAt(vec2 px)
{
    return texture(tex, px / frame.xy).rgb;
}

vec4 weights(float f)
{
    float f2 = f * f;
    float f3 = f2 * f;
    return vec4(-0.5 * f3 + f2 - 0.5 * f,
                 1.5 * f3 - 2.5 * f2 + 1.0,
                -1.5 * f3 + 2.0 * f2 + 0.5 * f,
                 0.5 * f3 - 0.5 * f2);
}

vec3 bicubic(vec2 px)
{
    vec2 coord = px - 0.5;
    vec2 base = floor(coord);
    vec4 wx = weights(coord.x - base.x);
    vec4 wy = weights(coord.y - base.y);
    vec3 sum = vec3(0.0);
    for (int j = 0; j < 4; ++j) {
        for (int i = 0; i < 4; ++i) {
            vec2 at = base + vec2(float(i) - 1.0, float(j) - 1.0) + 0.5;
            sum += wx[i] * wy[j] * sampleAt(at);
        }
    }
    return sum;
}

bool same(vec3 a, vec3 b)
{
    return distance(a, b) < 0.02;
}

// Scale2x: each source pixel becomes a 2x2 block whose corners follow the neighbours.
vec3 scale2x(vec2 px)
{
    vec2 base = floor(px);
    vec2 frac = px - base;
    vec3 c = sampleAt(base + 0.5);
    vec3 l = sampleAt(base + vec2(-0.5, 0.5));
    vec3 r = sampleAt(base + vec2(1.5, 0.5));
    vec3 u = sampleAt(base + vec2(0.5, -0.5));
    vec3 d = sampleAt(base + vec2(0.5, 1.5));
    vec2 quarter = floor(frac * 2.0);
    vec3 colourOut = c;
    if (quarter.x < 1.0 && quarter.y < 1.0) {
        if (same(l, u) && !same(l, d) && !same(u, r))
            colourOut = l;
    } else if (quarter.x >= 1.0 && quarter.y < 1.0) {
        if (same(u, r) && !same(u, l) && !same(r, d))
            colourOut = r;
    } else if (quarter.x < 1.0 && quarter.y >= 1.0) {
        if (same(d, l) && !same(d, r) && !same(l, u))
            colourOut = l;
    } else {
        if (same(d, r) && !same(d, u) && !same(r, l))
            colourOut = r;
    }
    return colourOut;
}

// EASU-style: mix the bicubic result toward a sample taken along the cleaner diagonal of the cell.
vec3 enhanced(vec2 px)
{
    vec3 result = bicubic(px);
    vec2 base = floor(px);
    vec2 frac = px - base;
    vec3 p00 = sampleAt(base + 0.5);
    vec3 p10 = sampleAt(base + vec2(1.5, 0.5));
    vec3 p01 = sampleAt(base + vec2(0.5, 1.5));
    vec3 p11 = sampleAt(base + vec2(1.5, 1.5));
    float main = distance(p00, p11);
    float anti = distance(p10, p01);
    if (main + anti > 0.01) {
        float along = abs(main - anti) / (main + anti);
        float mixAmount = min(0.7, along * 1.4);
        vec3 directional;
        if (main < anti) {
            float t = (frac.x + frac.y) * 0.5;
            directional = mix(p00, p11, t);
        } else {
            float t = (frac.x + (1.0 - frac.y)) * 0.5;
            directional = mix(p10, p01, t);
        }
        result = mix(result, directional, mixAmount);
    }
    if (target.z > 0.0) {
        vec3 blur = 0.25 * (sampleAt(base + vec2(1.5, 0.5)) + sampleAt(base + vec2(-0.5, 0.5))
                          + sampleAt(base + vec2(0.5, 1.5)) + sampleAt(base + vec2(0.5, -0.5)));
        vec3 sharpened = result + (result - blur) * target.z;
        result = clamp(sharpened, min(result, blur), max(result, blur));
    }
    return result;
}

vec3 adjustColour(vec3 c)
{
    float luma = dot(c, vec3(0.299, 0.587, 0.114));
    c = mix(vec3(luma), c, colour.x);
    c = (c - 0.5) * colour.y + 0.5;
    c = pow(clamp(c, 0.0, 1.0), vec3(1.0 / max(colour.z, 0.05)));
    return clamp(c, 0.0, 1.0);
}

void main()
{
    vec2 px = vUv * frame.xy;
    int mode = int(target.w + 0.5);
    vec3 result;
    if (mode == 0)
        result = sampleAt(floor(px) + 0.5);
    else if (mode == 1)
        result = sampleAt(px);
    else if (mode == 3)
        result = scale2x(px);
    else
        result = enhanced(px);

    float shade = 1.0;
    if (crt.x > 0.0) {
        // One dark line per two guest rows keeps the pattern locked to the game's pixels.
        if (mod(floor(px.y), 2.0) < 1.0)
            shade *= 1.0 - crt.x;
        if (crt.y > 0.0) {
            vec2 centred = vUv * 2.0 - 1.0;
            float distanceFromCentre = length(centred);
            shade *= mix(1.0 - crt.y, 1.0, smoothstep(1.15, 0.35, distanceFromCentre));
        }
    }
    fragColor = vec4(adjustColour(result) * shade, 1.0);
}
