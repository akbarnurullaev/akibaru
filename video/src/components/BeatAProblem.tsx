import React from "react";
import {
  AbsoluteFill,
  interpolate,
  spring,
  useCurrentFrame,
  useVideoConfig,
} from "remotion";
import {
  BEAT_A_FRAMES,
  COLORS,
  FONT_MONO,
  FONT_SANS,
  ScenarioData,
} from "../scenarios";

export const BeatAProblem: React.FC<{ scenario: ScenarioData }> = ({
  scenario,
}) => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();

  const enter = spring({
    frame,
    fps,
    config: { damping: 20, stiffness: 135 },
  });

  const fadeOut = interpolate(
    frame,
    [BEAT_A_FRAMES - 12, BEAT_A_FRAMES],
    [1, 0],
    { extrapolateLeft: "clamp", extrapolateRight: "clamp" }
  );

  return (
    <AbsoluteFill
      style={{
        backgroundColor: COLORS.bg,
        fontFamily: FONT_SANS,
        color: COLORS.ink,
        opacity: fadeOut,
        padding: "96px 120px",
        display: "flex",
        flexDirection: "column",
        justifyContent: "space-between",
      }}
    >
      {/* Top Swiss Meta Row */}
      <div
        style={{
          display: "flex",
          alignItems: "center",
          justifyContent: "space-between",
          fontFamily: FONT_MONO,
          fontSize: 17,
          fontWeight: 700,
          letterSpacing: "0.08em",
          opacity: enter,
        }}
      >
        <span style={{ color: COLORS.muted }}>
          SCENARIO {scenario.number} / 04
        </span>
        <div style={{ display: "flex", alignItems: "center", gap: 16 }}>
          <span style={{ color: COLORS.ink }}>
            {scenario.flagName}: false
          </span>
          <span
            style={{
              backgroundColor: COLORS.red,
              color: COLORS.bg,
              padding: "6px 14px",
              fontSize: 15,
            }}
          >
            SAFEGUARD OFF
          </span>
        </div>
      </div>

      {/* Main Swiss Headline Block */}
      <div
        style={{
          opacity: enter,
          transform: `translateY(${(1 - enter) * 20}px)`,
        }}
      >
        <div
          style={{
            fontSize: 88,
            fontWeight: 700,
            letterSpacing: "-0.04em",
            lineHeight: 1.02,
            maxWidth: 1460,
          }}
        >
          {scenario.title}
        </div>
        <div
          style={{
            marginTop: 28,
            fontSize: 32,
            lineHeight: 1.38,
            color: COLORS.muted,
            maxWidth: 1280,
            fontWeight: 400,
          }}
        >
          {scenario.threatSummary}
        </div>
      </div>

      {/* Bottom Swiss Vector Strip (Flat #F5F5F5, zero borders) */}
      <div
        style={{
          display: "flex",
          gap: 24,
          opacity: enter,
          transform: `translateY(${(1 - enter) * 14}px)`,
        }}
      >
        {scenario.vectorPills.map((pill, i) => (
          <div
            key={pill}
            style={{
              flex: 1,
              backgroundColor: COLORS.surface,
              padding: "20px 26px",
              fontFamily: FONT_MONO,
              fontSize: 19,
              fontWeight: 600,
              color: COLORS.ink,
              display: "flex",
              alignItems: "center",
              gap: 12,
            }}
          >
            <span style={{ color: COLORS.muted, fontSize: 15 }}>
              0{i + 1}
            </span>
            <span>{pill}</span>
          </div>
        ))}
      </div>
    </AbsoluteFill>
  );
};
