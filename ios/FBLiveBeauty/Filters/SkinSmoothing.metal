#include <CoreImage/CoreImage.h>
#include <metal_stdlib>

using namespace metal;

/// Soft skin-tone mask in YCbCr space so smoothing and whitening target skin pixels only,
/// preserving crisp textures and true colors on eyes, eyebrows, hair, and products.
static inline float computeSkinMask(float3 rgb) {
    float cb = -0.168736f * rgb.r - 0.331264f * rgb.g + 0.500000f * rgb.b + 0.5f;
    float cr =  0.500000f * rgb.r - 0.418688f * rgb.g - 0.081312f * rgb.b + 0.5f;
    float luma = dot(rgb, float3(0.299f, 0.587f, 0.114f));

    float cbMask = smoothstep(0.27f, 0.34f, cb) * (1.0f - smoothstep(0.49f, 0.56f, cb));
    float crMask = smoothstep(0.50f, 0.55f, cr) * (1.0f - smoothstep(0.70f, 0.78f, cr));
    float lumaMask = smoothstep(0.10f, 0.22f, luma);

    return clamp(cbMask * crMask * lumaMask, 0.0f, 1.0f);
}

extern "C" {
    namespace coreimage {

        /// Fast single-pass 9-tap (3x3) beauty kernel:
        /// 1. Skin-tone-masked edge-preserving bilateral smoothing (zero blur on eyes, hair, products).
        /// 2. Subtle unsharp mask / crispness boost reusing the 3x3 neighborhood so video stays sharp.
        /// 3. Skin-masked natural rosy-white skin whitening (never blows out backgrounds).
        /// 4. Smooth shadow lift + SDR [0.0, 1.0] clamp for bright, vivid Facebook Live H.264 output.
        float4 skinSmoothingKernel(
            sampler src,
            float smoothStrength,
            float whitenStrength,
            float radius,
            float shadowLift,
            destination dest
        ) {
            float2 centerPos = dest.coord();
            float4 center = src.sample(src.transform(centerPos));
            float3 centerRGB = clamp(center.rgb, 0.0f, 1.0f);
            float skinMask = computeSkinMask(centerRGB);

            float3 resultRGB = centerRGB;

            // 1 & 2. Fast 9-tap (3x3) bilateral skin smoothing + crisp unsharp mask.
            if (smoothStrength > 0.001f) {
                float r = max(radius, 1.0f);
                const float2 offsets[8] = {
                    float2( r,  0.0f),
                    float2(-r,  0.0f),
                    float2( 0.0f,  r),
                    float2( 0.0f, -r),
                    float2( r,  r),
                    float2(-r,  r),
                    float2( r, -r),
                    float2(-r, -r)
                };
                const float spatialWeights[8] = {
                    0.85f, 0.85f, 0.85f, 0.85f,
                    0.55f, 0.55f, 0.55f, 0.55f
                };

                // Tight range sigma keeps eyelashes, eyebrows, lips, and product edges razor-sharp.
                float sigmaColor = mix(0.060f, 0.095f, smoothStrength);
                float invTwoSigmaSq = 1.0f / (2.0f * sigmaColor * sigmaColor);

                float3 bilateralSum = centerRGB;
                float bilateralWeight = 1.0f;
                float3 boxSum = centerRGB;

                for (int i = 0; i < 8; ++i) {
                    float3 sampleRGB = clamp(src.sample(src.transform(centerPos + offsets[i])).rgb, 0.0f, 1.0f);
                    boxSum += sampleRGB;

                    float3 diff = sampleRGB - centerRGB;
                    float distSq = dot(diff, diff);
                    float weight = spatialWeights[i] * exp(-distSq * invTwoSigmaSq);

                    bilateralSum += sampleRGB * weight;
                    bilateralWeight += weight;
                }

                float3 smoothedRGB = bilateralSum / bilateralWeight;
                float3 localAvg = boxSum * (1.0f / 9.0f);

                // Smooth strictly on skin pixels; keep non-skin pixels completely unblurred.
                float effectiveSmooth = clamp(smoothStrength * skinMask * 0.88f, 0.0f, 0.90f);
                resultRGB = mix(centerRGB, smoothedRGB, effectiveSmooth);

                // Subtle unsharp mask: crisp on eyes/hair/products, light micro-clarity on skin.
                float3 highFreq = centerRGB - localAvg;
                float sharpAmount = mix(0.26f, 0.06f, skinMask);
                resultRGB += highFreq * sharpAmount;
            }

            // 3. Skin-masked natural whitening (smooth midtone lift + subtle rosy-cool balance).
            if (whitenStrength > 0.001f && skinMask > 0.001f) {
                float luma = dot(resultRGB, float3(0.299f, 0.587f, 0.114f));
                float midtoneGuard = smoothstep(0.06f, 0.88f, luma);
                float w = whitenStrength * skinMask;

                // Concave luminance lift brightens skin evenly without clipping highlights.
                float lift = w * 0.24f * midtoneGuard;
                resultRGB += lift * (1.0f - resultRGB);

                // Subtle rosy-cool tint ("trắng hồng") to counter indoor yellow dullness.
                resultRGB += w * float3(0.024f, 0.012f, 0.020f) * (1.0f - resultRGB);
            }

            // 4. Smooth shadow lift so Facebook's 8-bit Rec.709 H.264 encoder doesn't crush dark areas.
            if (shadowLift > 0.001f) {
                float luma = dot(resultRGB, float3(0.299f, 0.587f, 0.114f));
                float shadowRegion = 1.0f - smoothstep(0.0f, 0.55f, luma);
                resultRGB += (shadowLift * shadowRegion) * (1.0f - resultRGB);
            }

            return float4(clamp(resultRGB, 0.0f, 1.0f), center.a);
        }
    }
}
