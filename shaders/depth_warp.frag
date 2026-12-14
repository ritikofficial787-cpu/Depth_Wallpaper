#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform vec2 uImageSize;
uniform vec2 uTilt;
uniform vec2 uLayerShift;
uniform vec2 uDepthWarp;
uniform float uScale;
uniform sampler2D uTexture;
uniform sampler2D uDepthMap;

out vec4 fragColor;

void main() {
    vec2 frag = FlutterFragCoord().xy;
    vec2 uv = frag / max(uSize, vec2(1.0));

    // Aspect-fill (BoxFit.cover) preserving exact original artwork proportions.
    float screenAspect = uSize.x / max(uSize.y, 1.0);
    float imgAspect = uImageSize.x / max(uImageSize.y, 1.0);
    vec2 coverScale = vec2(1.0);
    if (screenAspect > imgAspect) {
        coverScale.y = imgAspect / screenAspect;
    } else {
        coverScale.x = screenAspect / imgAspect;
    }

    vec2 centered = (uv - 0.5) * coverScale / max(uScale, 1.0) + 0.5;
    vec2 baseUv = clamp(centered - uTilt * uLayerShift, 0.001, 0.999);
    float depthSample = texture(uDepthMap, baseUv).r;
    vec2 warpedUv = clamp(baseUv - uTilt * ((depthSample - 0.35) * uDepthWarp), 0.001, 0.999);

    fragColor = texture(uTexture, warpedUv);
}
