#include <CoreImage/CoreImage.h>
#include <metal_stdlib>

using namespace metal;

/// Soft skin-tone mask in YCbCr space so smoothing focuses on skin
/// while preserving crisp textures and true colors on products, hair, and clothing.
static inline float computeSkinMask(float3 rgb) {
    float cb = -0.168736f * rgb.r - 0.331264f * rgb.g + 0.500000f * rgb.b + 0.5f;
    float cr =  0.500000f * rgb.r - 0.418688f * rgb.g - 0.081312f * rgb.b + 0.5f;
    float luma = dot(rgb, float3(0.299f, 0.587f, 0.114f));

    float cbMask = smoothstep(0.27f, 0.34f, cb) * (1.0f - smoothstep(0.49f, 0.56f, cb));
    float crMask = smoothstep(0.50f, 0.55f, cr) * (1.0f - smoothstep(0.70f, 0.78f, cr));
    float lumaMask = smoothstep(0.12f, 0.24f, luma);

    return clamp(cbMask * crMask * lumaMask, 0.0f, 1.0f);
}

extern "C" {
    namespace coreimage {

        /// Fast 12-tap edge-preserving bilateral surface blur with subtle skin highlight lift.
        /// Keeps eyes, eyebrows, eyelashes, hair strands, and product details sharp at 60fps.
        float4 skinSmoothingKernel(sampler src, float intensity, float radius, destination dest) {
            float2 centerPos = dest.coord();
            float4 center = src.sample(src.transform(centerPos));

            if (intensity <= 0.001f) {
                return center;
            }

            float3 centerRGB = center.rgb;
            float skinMask = computeSkinMask(centerRGB);

            // Apply full smoothing to skin, and only light denoising elsewhere so products stay sharp.
            float effectiveStrength = intensity * mix(0.20f, 1.0f, skinMask);
            if (effectiveStrength <= 0.001f) {
                return center;
            }

            // Tight color-distance sigma preserves high-contrast edges (eyes, brows, text, hair).
            float sigmaColor = mix(0.065f, 0.105f, effectiveStrength);
            float invTwoSigmaSq = 1.0f / (2.0f * sigmaColor * sigmaColor);

            float rInner = max(radius * 0.5f, 1.0f);
            float rOuter = max(radius, 1.5f);
            float diagOuter = rOuter * 0.70710678f;

            const float2 offsets[12] = {
                float2( rInner,  0.0f),
                float2(-rInner,  0.0f),
                float2( 0.0f,    rInner),
                float2( 0.0f,   -rInner),
                float2( rOuter,  0.0f),
                float2(-rOuter,  0.0f),
                float2( 0.0f,    rOuter),
                float2( 0.0f,   -rOuter),
                float2( diagOuter,  diagOuter),
                float2(-diagOuter,  diagOuter),
                float2( diagOuter, -diagOuter),
                float2(-diagOuter, -diagOuter)
            };

            const float spatialWeights[12] = {
                0.90f, 0.90f, 0.90f, 0.90f,
                0.55f, 0.55f, 0.55f, 0.55f,
                0.50f, 0.50f, 0.50f, 0.50f
            };

            float3 sumColor = centerRGB;
            float sumWeight = 1.0f;

            for (int i = 0; i < 12; ++i) {
                float3 sampleRGB = src.sample(src.transform(centerPos + offsets[i])).rgb;
                float3 diff = sampleRGB - centerRGB;
                float distSq = dot(diff, diff);
                float rangeWeight = exp(-distSq * invTwoSigmaSq);
                float weight = spatialWeights[i] * rangeWeight;

                sumColor += sampleRGB * weight;
                sumWeight += weight;
            }

            float3 smoothedRGB = sumColor / sumWeight;

            // Blend original and edge-preserved smoothed image.
            float3 resultRGB = mix(centerRGB, smoothedRGB, effectiveStrength * 0.85f);

            // Subtle midtone/highlight radiance lift on skin without clipping highlights.
            float highlightLift = intensity * 0.055f * skinMask;
            resultRGB += highlightLift * resultRGB * (1.0f - resultRGB);

            return float4(clamp(resultRGB, 0.0f, 1.0f), center.a);
        }
    }
}
