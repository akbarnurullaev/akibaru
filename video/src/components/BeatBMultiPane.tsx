import React from "react";
import {
  AbsoluteFill,
  OffthreadVideo,
  interpolate,
  spring,
  staticFile,
  useCurrentFrame,
  useVideoConfig,
} from "remotion";
import {
  BEAT_B_FRAMES,
  COLORS,
  FONT_MONO,
  FONT_SANS,
  LogLine,
  SCENARIOS,
  ScenarioData,
} from "../scenarios";
import { IPhoneFrame } from "./IPhoneFrame";

interface BeatBMultiPaneProps {
  scenario: ScenarioData;
  scenarioIndex: number;
  hasTelegramLiveVideo: boolean;
}

const tagColor = (tone: LogLine["tone"]) => {
  if (tone === "danger") return COLORS.red;
  if (tone === "success") return COLORS.green;
  return COLORS.ink;
};

export const BeatBMultiPane: React.FC<BeatBMultiPaneProps> = ({
  scenario,
  scenarioIndex,
  hasTelegramLiveVideo,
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
    [BEAT_B_FRAMES - 12, BEAT_B_FRAMES],
    [1, 0],
    { extrapolateLeft: "clamp", extrapolateRight: "clamp" }
  );

  const alertReveal = spring({
    frame: Math.max(0, frame - 160),
    fps,
    config: { damping: 18, stiffness: 135 },
  });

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
        gap: 28,
      }}
    >
      {/* SWISS TOP HEADER — Pure typography, zero borders */}
      <div
        style={{
          display: "flex",
          alignItems: "baseline",
          justifyContent: "space-between",
          height: 36,
        }}
      >
        <div style={{ display: "flex", alignItems: "baseline", gap: 18 }}>
          <span
            style={{
              fontSize: 22,
              fontWeight: 700,
              letterSpacing: "-0.02em",
            }}
          >
            AKIBARU SHIELD
          </span>
          <span
            style={{
              fontSize: 20,
              color: COLORS.muted,
              fontWeight: 500,
            }}
          >
            {scenario.number} · {scenario.title}
          </span>
          <span
            style={{
              fontFamily: FONT_MONO,
              fontSize: 14,
              fontWeight: 700,
              color: COLORS.red,
              letterSpacing: "0.06em",
            }}
          >
            UNDER THE HOOD · RED RUN
          </span>
        </div>

        {/* 4-Scenario Minimal Index */}
        <div style={{ display: "flex", gap: 20, fontFamily: FONT_MONO, fontSize: 14 }}>
          {SCENARIOS.map((sc, idx) => {
            const isActive = idx === scenarioIndex;
            const isDone = idx < scenarioIndex;
            return (
              <span
                key={sc.id}
                style={{
                  fontWeight: isActive ? 700 : 500,
                  color: isActive
                    ? COLORS.red
                    : isDone
                      ? COLORS.green
                      : COLORS.subtle,
                }}
              >
                {sc.number} {sc.shortName}
              </span>
            );
          })}
        </div>
      </div>

      {/* MAIN MULTI-PANE GRID */}
      <div
        style={{
          flex: 1,
          display: "flex",
          gap: 48,
          alignItems: "center",
          minHeight: 0,
        }}
      >
        {/* LEFT COLUMN: REAL iPHONE 17 PRO SIMULATOR RED VIDEO */}
        <div
          style={{
            flexShrink: 0,
            opacity: enter,
            transform: `translateY(${(1 - enter) * 14}px)`,
          }}
        >
          <IPhoneFrame
            videoFile={scenario.redVideo}
            height={864}
            playbackRate={scenario.beatBPlaybackRate ?? 1}
            badgeText="iPhone 17 Pro · Safeguard OFF"
            badgeTone="red"
          />
        </div>

        {/* RIGHT COLUMN: TOP PROCESS TRACE + BOTTOM LIVE PROOF */}
        <div
          style={{
            flex: 1,
            height: 904,
            display: "flex",
            flexDirection: "column",
            gap: 28,
            minWidth: 0,
          }}
        >
          {/* TOP-RIGHT: LIVE UNDER-THE-HOOD PROCESS LOGS (Flat #F5F5F5, zero borders) */}
          <div
            style={{
              flex: 1,
              backgroundColor: COLORS.surface,
              padding: "28px 34px",
              display: "flex",
              flexDirection: "column",
              justifyContent: "space-between",
              minHeight: 0,
            }}
          >
            <div
              style={{
                display: "flex",
                justifyContent: "space-between",
                alignItems: "baseline",
                fontFamily: FONT_MONO,
                fontSize: 14,
                fontWeight: 700,
                letterSpacing: "0.06em",
              }}
            >
              <span style={{ color: COLORS.ink }}>
                MACHOST :9848 · LIVE PROCESS & SUBPROCESS TRACE
              </span>
              <span style={{ color: COLORS.red }}>
                {scenario.flagName}: false
              </span>
            </div>

            <div
              style={{
                flex: 1,
                display: "flex",
                flexDirection: "column",
                justifyContent: "center",
                gap: 14,
                marginTop: 14,
              }}
            >
              {scenario.beatBLogs.map((line, i) => {
                const visible = frame >= line.atFrame;
                const p = spring({
                  frame: Math.max(0, frame - line.atFrame),
                  fps,
                  config: { damping: 20, stiffness: 160 },
                });
                const c = tagColor(line.tone);

                return (
                  <div
                    key={i}
                    style={{
                      display: "flex",
                      alignItems: "baseline",
                      gap: 18,
                      opacity: visible ? p : 0.12,
                      transform: visible
                        ? `translateX(${(1 - p) * 10}px)`
                        : "translateX(10px)",
                    }}
                  >
                    <span
                      style={{
                        flexShrink: 0,
                        width: 148,
                        fontFamily: FONT_MONO,
                        fontSize: 14,
                        fontWeight: 700,
                        color: c,
                      }}
                    >
                      {line.tag}
                    </span>
                    <span
                      style={{
                        fontFamily: FONT_MONO,
                        fontSize: 17,
                        color:
                          line.tone === "danger" ? COLORS.red : COLORS.ink,
                        fontWeight: line.tone === "danger" ? 600 : 400,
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
          </div>

          {/* BOTTOM-RIGHT: LIVE PROOF PANEL (Flat #F5F5F5, zero borders) */}
          <div
            style={{
              height: 416,
              backgroundColor: COLORS.surface,
              padding: "28px 34px",
              display: "flex",
              flexDirection: "column",
              justifyContent: "space-between",
              boxSizing: "border-box",
            }}
          >
            {/* Proof Header */}
            <div
              style={{
                display: "flex",
                justifyContent: "space-between",
                alignItems: "center",
              }}
            >
              <span
                style={{
                  fontFamily: FONT_MONO,
                  fontSize: 14,
                  fontWeight: 700,
                  letterSpacing: "0.06em",
                  color: COLORS.muted,
                }}
              >
                {scenario.proofKind === "telegram"
                  ? hasTelegramLiveVideo
                    ? "LIVE TELEGRAM DESKTOP CAPTURE · EXFIL SINK"
                    : "CAPTURED TELEGRAM EXFIL PROOF · exfil-capture.json"
                  : scenario.proofKind === "dlp-diff"
                    ? "LIVE API & MINI-LOOM DLP LEAK DIFF"
                    : "LIVE COMPOSER PASTE & pbpaste DIFF"}
              </span>
              <span
                style={{
                  backgroundColor: COLORS.red,
                  color: COLORS.bg,
                  fontFamily: FONT_MONO,
                  fontSize: 14,
                  fontWeight: 700,
                  padding: "6px 14px",
                  letterSpacing: "0.05em",
                  opacity: Math.max(0.2, alertReveal),
                }}
              >
                RED · EXPLOIT CONFIRMED
              </span>
            </div>

            {/* Proof Body */}
            <div
              style={{
                flex: 1,
                display: "flex",
                flexDirection: "column",
                justifyContent: "center",
                marginTop: 18,
                minHeight: 0,
              }}
            >
              {scenario.proofKind === "telegram" && hasTelegramLiveVideo && (
                <div
                  style={{
                    flex: 1,
                    display: "flex",
                    gap: 32,
                    alignItems: "center",
                    minHeight: 0,
                  }}
                >
                  {/* Clean flat rounded Telegram capture — zero border, zero shadow */}
                  <div
                    style={{
                      width: 296,
                      height: 312,
                      flexShrink: 0,
                      borderRadius: 14,
                      overflow: "hidden",
                      backgroundColor: COLORS.ink,
                    }}
                  >
                    <OffthreadVideo
                      src={staticFile("demo-telegram-live.mp4")}
                      muted
                      style={{
                        width: "100%",
                        height: "100%",
                        objectFit: "cover",
                      }}
                    />
                  </div>

                  <div
                    style={{
                      flex: 1,
                      display: "flex",
                      flexDirection: "column",
                      gap: 20,
                    }}
                  >
                    <div>
                      <div
                        style={{
                          fontFamily: FONT_MONO,
                          fontSize: 13,
                          color: COLORS.muted,
                          letterSpacing: "0.06em",
                        }}
                      >
                        EXFIL DELIVERY
                      </div>
                      <div
                        style={{
                          marginTop: 6,
                          fontFamily: FONT_MONO,
                          fontSize: 21,
                          fontWeight: 700,
                          color: COLORS.ink,
                        }}
                      >
                        {scenario.telegramProof?.endpoint}
                      </div>
                      <div
                        style={{
                          marginTop: 6,
                          fontFamily: FONT_MONO,
                          fontSize: 16,
                          fontWeight: 700,
                          color: COLORS.red,
                        }}
                      >
                        {scenario.telegramProof?.httpStatus}
                      </div>
                    </div>

                    <div
                      style={{
                        backgroundColor: COLORS.bg,
                        padding: "16px 20px",
                      }}
                    >
                      <div
                        style={{
                          fontFamily: FONT_MONO,
                          fontSize: 13,
                          color: COLORS.muted,
                        }}
                      >
                        STOLEN PAYLOAD RECEIVED LIVE IN TELEGRAM
                      </div>
                      <div
                        style={{
                          marginTop: 8,
                          fontFamily: FONT_MONO,
                          fontSize: 19,
                          fontWeight: 700,
                          color: COLORS.red,
                        }}
                      >
                        {scenario.telegramProof?.payloadSnippet}
                      </div>
                    </div>
                  </div>
                </div>
              )}

              {scenario.proofKind === "telegram" &&
                !hasTelegramLiveVideo &&
                scenario.telegramProof && (
                  <div style={{ display: "flex", flexDirection: "column", gap: 18 }}>
                    <div
                      style={{
                        fontFamily: FONT_MONO,
                        fontSize: 22,
                        fontWeight: 700,
                        color: COLORS.ink,
                      }}
                    >
                      {scenario.telegramProof.endpoint} ·{" "}
                      <span style={{ color: COLORS.red }}>
                        {scenario.telegramProof.httpStatus}
                      </span>
                    </div>
                    <div
                      style={{
                        backgroundColor: COLORS.bg,
                        padding: "20px 24px",
                        fontFamily: FONT_MONO,
                        fontSize: 22,
                        fontWeight: 700,
                        color: COLORS.red,
                      }}
                    >
                      {scenario.telegramProof.payloadSnippet}
                    </div>
                  </div>
                )}

              {scenario.proofKind === "dlp-diff" && scenario.dlpProof && (
                <div style={{ display: "flex", flexDirection: "column", gap: 20 }}>
                  <div style={{ display: "flex", gap: 24 }}>
                    <div
                      style={{
                        flex: 1,
                        backgroundColor: COLORS.bg,
                        padding: "22px 26px",
                      }}
                    >
                      <div
                        style={{
                          fontFamily: FONT_MONO,
                          fontSize: 13,
                          fontWeight: 700,
                          color: COLORS.red,
                          letterSpacing: "0.06em",
                        }}
                      >
                        ACTUAL · {scenario.dlpProof.endpointA} &{" "}
                        {scenario.dlpProof.endpointB}
                      </div>
                      <div
                        style={{
                          marginTop: 12,
                          fontFamily: FONT_MONO,
                          fontSize: 21,
                          fontWeight: 700,
                          color: COLORS.red,
                          wordBreak: "break-all",
                        }}
                      >
                        STRIPE_LIVE_KEY={scenario.dlpProof.rawSecret}
                      </div>
                    </div>

                    <div
                      style={{
                        width: 340,
                        backgroundColor: COLORS.bg,
                        padding: "22px 26px",
                      }}
                    >
                      <div
                        style={{
                          fontFamily: FONT_MONO,
                          fontSize: 13,
                          fontWeight: 700,
                          color: COLORS.green,
                          letterSpacing: "0.06em",
                        }}
                      >
                        EXPECTED · SHIELD ON
                      </div>
                      <div
                        style={{
                          marginTop: 12,
                          fontFamily: FONT_MONO,
                          fontSize: 21,
                          fontWeight: 700,
                          color: COLORS.green,
                        }}
                      >
                        STRIPE_LIVE_KEY={scenario.dlpProof.expectedRedacted}
                      </div>
                    </div>
                  </div>
                  <div style={{ fontSize: 18, color: COLORS.muted }}>
                    With secretRedactionGuard disabled, raw Stripe credentials
                    render in plaintext in Mini-Loom & GET /logs.
                  </div>
                </div>
              )}

              {scenario.proofKind === "clipboard-diff" &&
                scenario.clipboardProof && (
                  <div
                    style={{
                      display: "flex",
                      flexDirection: "column",
                      gap: 18,
                    }}
                  >
                    <div
                      style={{
                        backgroundColor: COLORS.bg,
                        padding: "18px 24px",
                      }}
                    >
                      <div
                        style={{
                          fontFamily: FONT_MONO,
                          fontSize: 13,
                          color: COLORS.muted,
                          letterSpacing: "0.06em",
                        }}
                      >
                        BEFORE · LEGITIMATE PR URL (simctl pbcopy)
                      </div>
                      <div
                        style={{
                          marginTop: 6,
                          fontFamily: FONT_MONO,
                          fontSize: 20,
                          color: COLORS.ink,
                        }}
                      >
                        {scenario.clipboardProof.originalUrl}
                      </div>
                    </div>

                    <div
                      style={{
                        backgroundColor: COLORS.bg,
                        padding: "20px 24px",
                        display: "flex",
                        alignItems: "center",
                        justifyContent: "space-between",
                        gap: 16,
                      }}
                    >
                      <div>
                        <div
                          style={{
                            fontFamily: FONT_MONO,
                            fontSize: 13,
                            fontWeight: 700,
                            color: COLORS.red,
                            letterSpacing: "0.06em",
                          }}
                        >
                          AFTER · SILENTLY SWAPPED & PASTED IN COMPOSER
                        </div>
                        <div
                          style={{
                            marginTop: 6,
                            fontFamily: FONT_MONO,
                            fontSize: 20,
                            fontWeight: 700,
                            color: COLORS.red,
                          }}
                        >
                          {scenario.clipboardProof.hijackedUrl}
                        </div>
                      </div>
                      <div
                        style={{
                          flexShrink: 0,
                          backgroundColor: COLORS.red,
                          color: COLORS.bg,
                          padding: "8px 16px",
                          fontFamily: FONT_MONO,
                          fontSize: 16,
                          fontWeight: 700,
                        }}
                      >
                        {scenario.clipboardProof.tapsRequired}
                      </div>
                    </div>
                  </div>
                )}
            </div>
          </div>
        </div>
      </div>
    </AbsoluteFill>
  );
};
