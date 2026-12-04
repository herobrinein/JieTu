#include <metal_stdlib>
using namespace metal;

struct BoundarySegment {
    int2 start;
    int2 end;
    float distanceAlongLine;
};

struct BoundaryProjection {
    int2 gridOrigin;
    float2 screenOrigin;
    float2 xDirection;
    float2 yDirection;
    float2 viewSize;
    float pointsPerMapPoint;
    float antialias;
};

struct BoundaryPaint {
    float4 color;
    float radius;
    float dotLength;
    float period;
    uint maskCount;
};

struct BoundaryVertex {
    float4 position [[position]];
    float2 screenPosition;
    float2 linePosition;
    float2 segment [[flat]];
};

vertex BoundaryVertex boundaryVertex(uint vertexID [[vertex_id]],
                                     uint instanceID [[instance_id]],
                                     const device BoundarySegment *segments [[buffer(0)]],
                                     constant BoundaryProjection &projection [[buffer(1)]],
                                     constant BoundaryPaint &paint [[buffer(2)]]) {
    BoundarySegment segment = segments[instanceID];
    float2 start = float2(segment.start - projection.gridOrigin) * 0.25;
    float2 end = float2(segment.end - projection.gridOrigin) * 0.25;

    float2 first = projection.screenOrigin + start.x * projection.xDirection + start.y * projection.yDirection;
    float2 vector = (end.x - start.x) * projection.xDirection + (end.y - start.y) * projection.yDirection;
    float lengthInPoints = length(vector);
    float2 tangent = lengthInPoints > 0.00001 ? vector / lengthInPoints : float2(1, 0);
    float2 normal = float2(-tangent.y, tangent.x);
    float extent = paint.radius + projection.antialias;
    bool atEnd = vertexID >= 2;
    float x = atEnd ? lengthInPoints + extent : -extent;
    float y = (vertexID & 1) == 0 ? -extent : extent;
    float2 point = first + x * tangent + y * normal;
    float2 clip = point / projection.viewSize * float2(2.0, -2.0) + float2(-1.0, 1.0);
    float phase = paint.period > 0
        ? fmod(segment.distanceAlongLine * projection.pointsPerMapPoint, paint.period) : 0;
    return {float4(clip, 0, 1), point, float2(x, y), float2(lengthInPoints, phase)};
}

fragment float4 boundaryFragment(BoundaryVertex input [[stage_in]],
                                 constant BoundaryProjection &projection [[buffer(1)]],
                                 constant BoundaryPaint &paint [[buffer(2)]],
                                 constant float4 *masks [[buffer(3)]]) {
    for (uint index = 0; index < paint.maskCount; ++index) {
        float4 mask = masks[index];
        if (all(input.screenPosition >= mask.xy) && all(input.screenPosition <= mask.zw)) {
            discard_fragment();
        }
    }

    float x = input.linePosition.x;
    float lengthInPoints = input.segment.x;
    float distanceAlong = abs(x - clamp(x, 0.0, lengthInPoints));
    if (paint.period > 0) {
        float phase = input.segment.y;
        float periodStart = floor((x + phase) / paint.period) * paint.period - phase;
        distanceAlong = 1e10;
        // Check the nearest periods. Clipping an on interval to the segment also
        // preserves the dash at a vertex when adjoining segments share its phase.
        for (int offset = -1; offset <= 1; ++offset) {
            float start = periodStart + float(offset) * paint.period;
            float left = max(0.0, start);
            float right = min(lengthInPoints, start + paint.dotLength);
            if (left <= right) {
                distanceAlong = min(distanceAlong, abs(x - clamp(x, left, right)));
            }
        }
    }
    float distanceToStroke = length(float2(distanceAlong, input.linePosition.y));
    float fade = 1.0 - smoothstep(paint.radius - projection.antialias, paint.radius + projection.antialias, distanceToStroke);
    float alpha = fade * paint.color.a;
    return float4(paint.color.rgb * alpha, alpha);
}
