#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;
uniform vec2 uFold;
uniform vec2 uNormal;
uniform float uRadius;
uniform float uSpine;
uniform float uSheet;
uniform float uMirror;
uniform float uSpread;
uniform float uLift;
uniform vec3 uBackground;
uniform vec3 uPaper;
uniform vec4 uBounds;
uniform sampler2D uA;
uniform sampler2D uB;

out vec4 fragColor;

const float PI = 3.14159265;

vec2 uvOf(vec2 q) {
  vec2 uv = q / uSize;
  if (uMirror > 0.5) uv.x = 1.0 - uv.x;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return uv;
}

float sheetDistance(vec2 q) {
  vec2 c = (uBounds.xy + uBounds.zw) * 0.5;
  vec2 e = abs(q - c) - (uBounds.zw - uBounds.xy) * 0.5;
  // Outside, the true distance: shadows cast past a corner fade round it, not to a point.
  return length(max(e, 0.0)) + min(max(e.x, e.y), 0.0);
}

// One opaque sheet wrapped half a turn round a cylinder lying on the fold. Each pixel shows the
// topmost of: the sheet's back come over the roll, its front still down or rising, the page below.
void main() {
  vec2 p = FlutterFragCoord().xy;
  if (uMirror > 0.5) p.x = uSize.x - p.x;
  float r = max(uRadius, 1e-4);
  float d = dot(p - uFold, uNormal);
  float edge = max(uSize.x * 0.02, 1.0);

  // Unrolled: where on the flat sheet the lower and the upper layer over this pixel come from.
  float turn = clamp(d / r, 0.0, 1.0);
  float rise = r * (asin(turn) - turn);
  vec2 lower = p + uNormal * rise;
  vec2 upper = p + uNormal * (PI * r - 2.0 * d - rise);
  float over = sheetDistance(upper);
  bool back = d <= r && over <= 0.0;

  vec4 c;
  float light = 1.0;
  if (back || (d <= r && sheetDistance(lower) <= 0.0)) {
    // Both faces take the same light: full where the paper lies flat, falling off as it turns
    // away up the roll. The back also dims a little from the fold on, so the flap reads as lifted.
    light -= uLift * 0.38 * (1.0 - sqrt(1.0 - turn * turn));
    if (back) light -= uLift * 0.08 * (d > 0.0 ? 1.0 : 1.0 - smoothstep(0.0, 2.0 * r, -d));
    if (!back) {
      c = texture(uA, uvOf(lower));
      if (uSpread > 0.5) light *= 1.0 - uLift * 0.12 * exp(-abs(lower.x - uSpine) / (uSheet * 0.035));
    } else if (uSpread > 0.5) {
      c = texture(uB, uvOf(vec2(uSize.x - upper.x, upper.y)));
    } else {
      // A single page's back is paper with its own print showing faintly through.
      vec4 ink = texture(uA, uvOf(upper));
      c = vec4(uPaper * (1.0 - 0.10 * (ink.a - ink.rgb)), 1.0);
    }
  } else {
    c = uSpread > 0.5 && p.x < uSpine ? texture(uA, uvOf(p)) : texture(uB, uvOf(p));
  }

  // Shadows fall on whatever lies under the lifted paper: beside the edge that came over, and
  // from the roll onto the page it uncovers.
  if (!back) {
    float shadow = 0.34 * (1.0 - smoothstep(0.0, edge * 1.6, over));
    if (d > r) {
      vec2 foot = p - uNormal * (d - r);
      float fade = max(1.0 - (d - r) / (r * 2.5), 0.0);
      shadow = 0.36 * (1.0 - smoothstep(0.0, edge, sheetDistance(foot))) * fade * fade;
    }
    light *= 1.0 - uLift * shadow;
  }
  // Light only touches the picture, so everything outside it stays the reader background.
  fragColor = vec4(c.rgb * light + uBackground * (1.0 - c.a), 1.0);
}
