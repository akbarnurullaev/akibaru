import React from "react";
import {
  AbsoluteFill,
  interpolate,
  spring,
  useCurrentFrame,
  useVideoConfig,
} from "remotion";
import {
  BEAT_C_FRAMES,
  COLORS,
  FONT_MONO,
  FONT_SANS,
  LogLine,
  ScenarioData,
} from "../scenarios";
import { IPhoneFrame } from "./IPhoneFrame";

interface BeatCSideBySideProps {
  scenario: ScenarioData;
}

const toneColor = (tone: LogLine["tone"]) => {
  if (tone === "danger") return COLORS.red;
  if (tone === "success") return COLORS.green;
  return COLORS.ink;
};

export const BeatCSideBySide: React.FC<BeatCSideBySideProps> = ({
  scenario,
}) => {
  const frame = useCurrentFrame();
  const { fps } = useVideoConfig();

  const enter = spring({
    frame,
    fps,
    config: { damping: 20, stiffness: 130 },
  });

  const fadeOut = interpolate(
    frame,
    [BEAT_C_FRAMES - 12, BEAT_C_FRAMES],
    [1, 0],
    { extrapolateLeft: "clamp", extrapolateRight: "clamp" }
  );

  const renderMiniLogs = (logs: LogLine[], title: string, titleColor: string) => (
    <div
      style={{
        flex: 1,
        backgroundColor: COLORS.surface,
        padding: "18px 24px",
        display: "flex",
        flexDirection: "column",
        gap: 10,
        minWidth: 0,
      }}
    >
      <div
        style={{
          fontFamily: FONT_MONO,
          fontSize: 13,
          fontWeight: 700,
          letterSpacing: "0.08em",
          color: titleColor,
        }}
      >
        {title}
      </div>
      {logs.map((line, i) => {
        const visible = frame >= line.atFrame;
        const p = spring({
          frame: Math.max(0, frame - line.atFrame),
          fps,
          config: { damping: 20, stiffness: 160 },
        });
        const c = toneColor(line.tone);
        return (
          <div
            key={i}
            style={{
              display: "flex",
              alignItems: "baseline",
              gap: 12,
              opacity: visible ? p : 0.14,
              fontFamily: FONT_MONO,
              fontSize: 15,
            }}
          >
            <span
              style={{
                flexShrink: 0,
                width: 112,
                color: c,
                fontWeight: 700,
                fontSize: 13,
              }}
            >
              {line.tag}
            </span>
            <span
              style={{
                color: c,
                fontWeight: line.tone === "neutral" ? 400 : 600,
                whiteSpace: "nowrap",
                overflow: "hidden",
                textOverflow: "ellipsis",
              }}
            >
              {line.text}
            </span>
          </div>
        );
      })}
    </div>
  );

  return (
    <AbsoluteFill
      style={{
        backgroundColor: COLORS.bg,
        fontFamily: FONT_SANS,
        color: COLORS.ink,
        opacity: fadeOut,
        padding: "40px 72px 44px 72px",
        display: "flex",
        flexDirection: "column",
        gap: 24,
      }}
    >
      {/* SWISS TOP HEADER */}
      <div
        style={{
          display: "flex",
          alignItems: "baseline",
          justifyContent: "space-between",
          height: 36,
        }}
      >
        <div style={{ display: "flex", alignItems: "baseline", gap: 16 }}>
          <span
            style={{
              fontSize: 22,
              fontWeight: 700,
              letterSpacing: "-0.02em",
            }}
          >
            {scenario.number} · {scenario.title}
          </span>
        </div>
        <span
          style={{
            fontFamily: FONT_MONO,
            fontSize: 15,
            fontWeight: 700,
            color: COLORS.muted,
            letterSpacing: "0.06em",
          }}
        >
          2× SPEED · SIDE-BY-SIDE PROOF · RED vs. GREEN
        </span>
      </div>

      {/* MIDDLE: SIDE-BY-SIDE RED vs GREEN (Flat #F5F5F5 panels, zero borders) */}
      <div
        style={{
          flex: 1,
          display: "flex",
          alignItems: "center",
          gap: 32,
          minHeight: 0,
          opacity: enter,
          transform: `translateY(${(1 - enter) * 14}px)`,
        }}
      >
        {/* LEFT COLUMN: SAFEGUARD OFF (RED) */}
        <div
          style={{
            flex: 1,
            height: 696,
            backgroundColor: COLORS.surface,
            padding: "28px 36px",
            display: "flex",
            alignItems: "center",
            gap: 34,
            boxSizing: "border-box",
          }}
        >
          <IPhoneFrame
            videoFile={scenario.redVideo}
            height={620}
            playbackRate={2}
          />
          <div
            style={{
              flex: 1,
              display: "flex",
              flexDirection: "column",
              gap: 18,
            }}
          >
            <div
              style={{
                alignSelf: "flex-start",
                backgroundColor: COLORS.red,
                color: COLORS.bg,
                padding: "7px 16px",
                fontFamily: FONT_MONO,
                fontSize: 15,
                fontWeight: 700,
                letterSpacing: "0.06em",
              }}
            >
              SAFEGUARD OFF · RED
            </div>
            <div
              style={{
                fontFamily: FONT_MONO,
                fontSize: 17,
                color: COLORS.muted,
              }}
            >
              {scenario.flagName}: false
            </div>
            <div
              style={{
                fontSize: 30,
                fontWeight: 700,
                lineHeight: 1.2,
                letterSpacing: "-0.025em",
                color: COLORS.ink,
              }}
            >
              {scenario.beatCRedHeadline}
            </div>
            <div
              style={{
                marginTop: 8,
                fontFamily: FONT_MONO,
                fontSize: 15,
                fontWeight: 700,
                color: COLORS.red,
              }}
            >
              e2e verdict: ASSERTION_FAILED
            </div>
          </div>
        </div>

        {/* RIGHT COLUMN: SAFEGUARD ON (GREEN) */}
        <div
          style={{
            flex: 1,
            height: 696,
            backgroundColor: COLORS.surface,
            padding: "28px 36px",
            display: "flex",
            alignItems: "center",
            gap: 34,
            boxSizing: "border-box",
          }}
        >
          <IPhoneFrame
            videoFile={scenario.greenVideo}
            height={620}
            playbackRate={2}
          />
          <div
            style={{
              flex: 1,
              display: "flex",
              flexDirection: "column",
              gap: 18,
            }}
          >
            <div
              style={{
                alignSelf: "flex-start",
                backgroundColor: COLORS.green,
                color: COLORS.bg,
                padding: "7px 16px",
                fontFamily: FONT_MONO,
                fontSize: 15,
                fontWeight: 700,
                letterSpacing: "0.06em",
              }}
            >
              SAFEGUARD ON · GREEN
            </div>
            <div
              style={{
                fontFamily: FONT_MONO,
                fontSize: 17,
                color: COLORS.muted,
              }}
            >
              {scenario.flagName}: true
            </div>
            <div
              style={{
                fontSize: 30,
                fontWeight: 700,
                lineHeight: 1.2,
                letterSpacing: "-0.025em",
                color: COLORS.ink,
              }}
            >
              {scenario.beatCGreenHeadline}
            </div>
            <div
              style={{
                marginTop: 8,
                fontFamily: FONT_MONO,
                fontSize: 15,
                fontWeight: 700,
                color: COLORS.green,
              }}
            >
              e2e verdict: 5/5 PASSED (--repeat-each 5)
            </div>
          </div>
        </div>
      </div>

      {/* BOTTOM STRIP: SYNCHRONIZED RED vs GREEN LOGS */}
      <div
        style={{
          height: 172,
          display: "flex",
          gap: 32,
        }}
      >
        {renderMiniLogs(
          scenario.beatCRedLogs,
          "SYNCHRONIZED LOGS · RED RUN (SAFEGUARD OFF)",
          COLORS.red
        )}
        {renderMiniLogs(
          scenario.beatCGreenLogs,
          "SYNCHRONIZED LOGS · GREEN RUN (SAFEGUARD ON)",
          COLORS.green
        )}
      </div>
    </AbsoluteFill>
  );
};
