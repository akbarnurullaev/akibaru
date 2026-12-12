import React from "react";
import {
  AbsoluteFill,
  spring,
  useCurrentFrame,
  useVideoConfig,
} from "remotion";
import { COLORS, FONT_MONO, FONT_SANS, SCENARIOS } from "../scenarios";

export const Stage3Finale: React.FC = () => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();

  const hero = spring({
    frame,
    fps,
    config: { damping: 20, stiffness: 130 },
  });

  const stats = [
    { label: "ALL SUITES", value: "8/8 GREEN", color: COLORS.green, delay: 16 },
    {
      label: "ZERO FLAKES",
      value: "20/20 --repeat-each 5",
      color: COLORS.ink,
      delay: 28,
    },
    {
      label: "EXPLOITS VERIFIED",
      value: "4/4 RED PROVEN",
      color: COLORS.red,
      delay: 40,
    },
  ];

  return (
    <AbsoluteFill
      style={{
        backgroundColor: COLORS.bg,
        fontFamily: FONT_SANS,
        color: COLORS.ink,
        padding: "96px 120px",
        display: "flex",
        flexDirection: "column",
        justifyContent: "space-between",
      }}
    >
      {/* Top Meta */}
      <div
        style={{
          display: "flex",
          justifyContent: "space-between",
          fontFamily: FONT_MONO,
          fontSize: 16,
          color: COLORS.muted,
          letterSpacing: "0.08em",
        }}
      >
        <span>HO HO HACK 2026 · PROOF SUMMARY</span>
        <span style={{ color: COLORS.green, fontWeight: 700 }}>
          ALL 4 RED RUNS CAUGHT
        </span>
      </div>

      {/* Hero Title */}
      <div
        style={{
          opacity: hero,
          transform: `translateY(${(1 - hero) * 20}px)`,
        }}
      >
        <div
          style={{
            fontSize: 104,
            fontWeight: 700,
            letterSpacing: "-0.045em",
            lineHeight: 0.98,
          }}
        >
          Akibaru Shield.
        </div>
        <div
          style={{
            marginTop: 22,
            fontSize: 34,
            color: COLORS.muted,
            fontWeight: 400,
          }}
        >
          20/20 Green on{" "}
          <span
            style={{
              fontFamily: FONT_MONO,
              color: COLORS.ink,
              fontWeight: 600,
            }}
          >
            npx e2e run --repeat-each 5
          </span>
        </div>
      </div>

      {/* 3 Swiss Stat Blocks */}
      <div style={{ display: "flex", gap: 32 }}>
        {stats.map((st) => {
          const s = spring({
            frame: Math.max(0, frame - st.delay),
            fps,
            config: { damping: 18, stiffness: 135 },
          });
          return (
            <div
              key={st.value}
              style={{
                flex: 1,
                backgroundColor: COLORS.surface,
                padding: "32px 36px",
                opacity: s,
                transform: `translateY(${(1 - s) * 16}px)`,
              }}
            >
              <div
                style={{
                  fontFamily: FONT_MONO,
                  fontSize: 14,
                  color: COLORS.muted,
                  letterSpacing: "0.08em",
                }}
              >
                {st.label}
              </div>
              <div
                style={{
                  marginTop: 12,
                  fontFamily: FONT_MONO,
                  fontSize: 30,
                  fontWeight: 700,
                  color: st.color,
                }}
              >
                {st.value}
              </div>
            </div>
          );
        })}
      </div>

      {/* 4 Rules + Repo Footer */}
      <div
        style={{
          display: "flex",
          justifyContent: "space-between",
          alignItems: "baseline",
          opacity: hero,
        }}
      >
        <div style={{ display: "flex", gap: 28, fontFamily: FONT_MONO, fontSize: 16 }}>
          {SCENARIOS.map((sc) => (
            <span key={sc.id} style={{ color: COLORS.ink, fontWeight: 600 }}>
              <span style={{ color: COLORS.green }}>●</span> {sc.number}{" "}
              {sc.shortName}
            </span>
          ))}
        </div>
        <div
          style={{
            fontFamily: FONT_MONO,
            fontSize: 18,
            fontWeight: 700,
            color: COLORS.ink,
          }}
        >
          github.com/akbarnurullaev/akibaru
        </div>
      </div>
    </AbsoluteFill>
  );
};
