import React from "react";
import { OffthreadVideo, staticFile } from "remotion";
import { COLORS, FONT_MONO } from "../scenarios";

interface IPhoneFrameProps {
  videoFile: string;
  height: number;
  playbackRate?: number;
  badgeText?: string;
  badgeTone?: "red" | "green" | "neutral";
  startFrom?: number;
}

export const IPhoneFrame: React.FC<IPhoneFrameProps> = ({
  videoFile,
  height,
  playbackRate = 1,
  badgeText,
  badgeTone = "neutral",
  startFrom = 0,
}) => {
  // iPhone 17 Pro aspect ratio: 1206 / 2622 = 0.45995
  const bezelPad = Math.max(7, Math.round(height * 0.011));
  const screenHeight = height - bezelPad * 2;
  const screenWidth = Math.round(screenHeight * 0.462);
  const outerWidth = screenWidth + bezelPad * 2;
  const outerRadius = Math.round(height * 0.056);
  const innerRadius = Math.round(outerRadius - bezelPad * 0.8);

  const dotColor =
    badgeTone === "red"
      ? COLORS.red
      : badgeTone === "green"
        ? COLORS.green
        : COLORS.ink;

  return (
    <div
      style={{
        display: "flex",
        flexDirection: "column",
        alignItems: "center",
        gap: 12,
      }}
    >
      {badgeText && (
        <div
          style={{
            display: "inline-flex",
            alignItems: "center",
            gap: 8,
            fontFamily: FONT_MONO,
            fontSize: 14,
            fontWeight: 600,
            color: dotColor,
            letterSpacing: "0.04em",
            textTransform: "uppercase",
          }}
        >
          <span
            style={{
              width: 7,
              height: 7,
              borderRadius: "50%",
              backgroundColor: dotColor,
            }}
          />
          {badgeText}
        </div>
      )}

      {/* Flat Swiss solid silhouette — zero gradient, zero border, zero shadow */}
      <div
        style={{
          width: outerWidth,
          height,
          borderRadius: outerRadius,
          padding: bezelPad,
          backgroundColor: COLORS.ink,
          boxSizing: "border-box",
        }}
      >
        <div
          style={{
            width: screenWidth,
            height: screenHeight,
            borderRadius: innerRadius,
            overflow: "hidden",
            backgroundColor: COLORS.bg,
          }}
        >
          <OffthreadVideo
            src={staticFile(videoFile)}
            muted
            playbackRate={playbackRate}
            startFrom={startFrom}
            style={{
              width: "100%",
              height: "100%",
              objectFit: "cover",
            }}
          />
        </div>
      </div>
    </div>
  );
};
