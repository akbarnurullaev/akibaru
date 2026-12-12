import React from "react";
import {
  AbsoluteFill,
  interpolate,
  spring,
  useCurrentFrame,
  useVideoConfig,
} from "remotion";
import { COLORS, FONT_MONO, FONT_SANS } from "../scenarios";

export const Stage1Overview: React.FC = () => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();

  const partAOpacity = interpolate(frame, [0, 16, 148, 165], [0, 1, 1, 0], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
  });
  const partBOpacity = interpolate(frame, [162, 178, 344, 360], [0, 1, 1, 0], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
  });

  const heroSpring = spring({
    frame,
    fps,
    config: { damping: 20, stiffness: 130 },
  });

  const archColumns = [
    {
      index: "01",
      title: "iPhone 17 Pro Client",
      subtitle: "SwiftUI · Mini-Loom · Live Toggles",
      delay: 22,
    },
    {
      index: "02",
      title: "MacHost :9848",
      subtitle: "Spaces · AddonStore · PTY · Guardrails",
      delay: 36,
    },
    {
      index: "03",
      title: "Autonomous Agents",
      subtitle: "tmux · Shell · Code · Clipboard",
      delay: 50,
    },
  ];

  const trifecta = [
    {
      num: "RISK 01",
      title: "Private .env",
      desc: "Production API & Stripe keys on disk",
      delay: 175,
    },
    {
      num: "RISK 02",
      title: "Untrusted Logs & PRs",
      desc: "Malicious widgets, prompts & OSC 52",
      delay: 190,
    },
    {
      num: "RISK 03",
      title: "Live Shell, UI & Clipboard",
      desc: "Direct execution & iOS pasteboard access",
      delay: 205,
    },
  ];

  const guards = [
    "01 Clickjacking Guard",
    "02 Cross-Space 403",
    "03 Secret Leak DLP",
    "04 OSC 52 Clipboard",
  ];

  const shieldSpring = spring({
    frame: Math.max(0, frame - 235),
    fps,
    config: { damping: 18, stiffness: 125 },
  });

  return (
    <AbsoluteFill
      style={{
        backgroundColor: COLORS.bg,
        fontFamily: FONT_SANS,
        color: COLORS.ink,
      }}
    >
      {/* PART A: AKIBARU ARCHITECTURE OVERVIEW */}
      {frame < 170 && (
        <AbsoluteFill
          style={{
            opacity: partAOpacity,
            padding: "96px 120px",
            display: "flex",
            flexDirection: "column",
            justifyContent: "space-between",
          }}
        >
          {/* Swiss Top Eyebrow */}
          <div
            style={{
              display: "flex",
              justifyContent: "space-between",
              alignItems: "center",
              fontFamily: FONT_MONO,
              fontSize: 16,
              color: COLORS.muted,
              letterSpacing: "0.08em",
              textTransform: "uppercase",
            }}
          >
            <span>HO HO HACK · CHALLENGE I · AGENTIC AI × E2E</span>
            <span>00 / OVERVIEW</span>
          </div>

          {/* Hero Block — Left-aligned Swiss Typography */}
          <div
            style={{
              transform: `translateY(${(1 - heroSpring) * 20}px)`,
            }}
          >
            <div
              style={{
                fontSize: 112,
                fontWeight: 700,
                letterSpacing: "-0.045em",
                lineHeight: 0.98,
                color: COLORS.ink,
              }}
            >
              Akibaru Shield.
            </div>
            <div
              style={{
                marginTop: 28,
                fontSize: 38,
                fontWeight: 400,
                color: COLORS.muted,
                letterSpacing: "-0.02em",
                maxWidth: 1180,
                lineHeight: 1.25,
              }}
            >
              Prove your autonomous coding agent can be trusted — end to end on
              macOS and iPhone.
            </div>
          </div>

          {/* 3-Column Swiss Grid (Zero borders, flat #F5F5F5 band) */}
          <div style={{ display: "flex", gap: 32 }}>
            {archColumns.map((col) => {
              const s = spring({
                frame: Math.max(0, frame - col.delay),
                fps,
                config: { damping: 18, stiffness: 135 },
              });
              return (
                <div
                  key={col.index}
                  style={{
                    flex: 1,
                    backgroundColor: COLORS.surface,
                    padding: "32px 36px",
                    opacity: s,
                    transform: `translateY(${(1 - s) * 18}px)`,
                  }}
                >
                  <div
                    style={{
                      fontFamily: FONT_MONO,
                      fontSize: 15,
                      fontWeight: 600,
                      color: COLORS.muted,
                      letterSpacing: "0.08em",
                    }}
                  >
                    {col.index}
                  </div>
                  <div
                    style={{
                      marginTop: 14,
                      fontSize: 28,
                      fontWeight: 700,
                      letterSpacing: "-0.025em",
                      color: COLORS.ink,
                    }}
                  >
                    {col.title}
                  </div>
                  <div
                    style={{
                      marginTop: 8,
                      fontSize: 19,
                      color: COLORS.muted,
                    }}
                  >
                    {col.subtitle}
                  </div>
                </div>
              );
            })}
          </div>
        </AbsoluteFill>
      )}

      {/* PART B: LETHAL TRIFECTA -> AKIBARU SHIELD */}
      {frame >= 160 && (
        <AbsoluteFill
          style={{
            opacity: partBOpacity,
            padding: "88px 120px",
            display: "flex",
            flexDirection: "column",
            justifyContent: "space-between",
          }}
        >
          {/* Header */}
          <div>
            <div
              style={{
                fontFamily: FONT_MONO,
                fontSize: 16,
                fontWeight: 700,
                color: COLORS.red,
                letterSpacing: "0.1em",
              }}
            >
              THE LETHAL TRIFECTA FOR AUTONOMOUS AGENTS
            </div>
            <div
              style={{
                marginTop: 14,
                fontSize: 68,
                fontWeight: 700,
                letterSpacing: "-0.035em",
                lineHeight: 1.04,
                color: COLORS.ink,
              }}
            >
              Three Capabilities. Four Real Attack Vectors.
            </div>
          </div>

          {/* 3 Swiss Columns for Trifecta */}
          <div style={{ display: "flex", gap: 32 }}>
            {trifecta.map((item) => {
              const s = spring({
                frame: Math.max(0, frame - item.delay),
                fps,
                config: { damping: 18, stiffness: 135 },
              });
              return (
                <div
                  key={item.num}
                  style={{
                    flex: 1,
                    backgroundColor: COLORS.surface,
                    padding: "32px 36px",
                    opacity: s,
                    transform: `translateY(${(1 - s) * 18}px)`,
                  }}
                >
                  <div
                    style={{
                      fontFamily: FONT_MONO,
                      fontSize: 14,
                      fontWeight: 700,
                      color: COLORS.red,
                      letterSpacing: "0.1em",
                    }}
                  >
                    {item.num}
                  </div>
                  <div
                    style={{
                      marginTop: 12,
                      fontSize: 30,
                      fontWeight: 700,
                      letterSpacing: "-0.025em",
                      color: COLORS.ink,
                    }}
                  >
                    {item.title}
                  </div>
                  <div
                    style={{
                      marginTop: 8,
                      fontSize: 20,
                      color: COLORS.muted,
                      lineHeight: 1.35,
                    }}
                  >
                    {item.desc}
                  </div>
                </div>
              );
            })}
          </div>

          {/* Resolution Band — Flat Black Ink Inversion + Minimal Green Label */}
          <div
            style={{
              backgroundColor: COLORS.ink,
              color: COLORS.bg,
              padding: "36px 44px",
              opacity: shieldSpring,
              transform: `translateY(${(1 - shieldSpring) * 18}px)`,
              display: "flex",
              flexDirection: "column",
              gap: 24,
            }}
          >
            <div
              style={{
                display: "flex",
                alignItems: "baseline",
                justifyContent: "space-between",
              }}
            >
              <div>
                <div
                  style={{
                    fontSize: 34,
                    fontWeight: 700,
                    letterSpacing: "-0.025em",
                  }}
                >
                  Akibaru Shield — 4 Deterministic Code-Level Guards
                </div>
                <div
                  style={{
                    marginTop: 6,
                    fontSize: 19,
                    color: "#B3B3B3",
                  }}
                >
                  Verified on real iPhone 17 Pro Simulator: 4/4 RED exploits
                  proven, 4/4 GREEN defenses locked.
                </div>
              </div>
              <div
                style={{
                  fontFamily: FONT_MONO,
                  fontSize: 16,
                  fontWeight: 700,
                  color: "#FFFFFF",
                  backgroundColor: COLORS.green,
                  padding: "8px 18px",
                  letterSpacing: "0.06em",
                }}
              >
                4×4 VERIFIED
              </div>
            </div>

            <div style={{ display: "flex", gap: 20 }}>
              {guards.map((g) => (
                <div
                  key={g}
                  style={{
                    flex: 1,
                    backgroundColor: "#1A1A1A",
                    padding: "14px 18px",
                    fontFamily: FONT_MONO,
                    fontSize: 17,
                    color: "#FFFFFF",
                    fontWeight: 600,
                  }}
                >
                  {g}
                </div>
              ))}
            </div>
          </div>
        </AbsoluteFill>
      )}
    </AbsoluteFill>
  );
};
