import React from "react";
import { Composition } from "remotion";
import { AkibaruReel, AkibaruReelProps } from "./AkibaruReel";
import { FPS, TOTAL_DURATION_FRAMES } from "./scenarios";

const HAS_TELEGRAM_LIVE_VIDEO = true;

export const RemotionRoot: React.FC = () => {
  return (
    <>
      <Composition<any, AkibaruReelProps>
        id="AkibaruReelSilent"
        component={AkibaruReel}
        durationInFrames={TOTAL_DURATION_FRAMES}
        fps={FPS}
        width={1920}
        height={1080}
        defaultProps={{
          enableSfx: false,
          hasTelegramLiveVideo: HAS_TELEGRAM_LIVE_VIDEO,
        }}
      />
      <Composition<any, AkibaruReelProps>
        id="AkibaruReelSFX"
        component={AkibaruReel}
        durationInFrames={TOTAL_DURATION_FRAMES}
        fps={FPS}
        width={1920}
        height={1080}
        defaultProps={{
          enableSfx: true,
          hasTelegramLiveVideo: HAS_TELEGRAM_LIVE_VIDEO,
        }}
      />
    </>
  );
};
