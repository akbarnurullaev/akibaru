import React from "react";
import { AbsoluteFill, Audio, Sequence, staticFile } from "remotion";
import {
  BEAT_A_FRAMES,
  BEAT_B_FRAMES,
  BEAT_C_FRAMES,
  COLORS,
  SCENARIOS,
  SCENARIO_FRAMES,
  STAGE1_FRAMES,
  STAGE3_FRAMES,
} from "./scenarios";
import { Stage1Overview } from "./components/Stage1Overview";
import { BeatAProblem } from "./components/BeatAProblem";
import { BeatBMultiPane } from "./components/BeatBMultiPane";
import { BeatCSideBySide } from "./components/BeatCSideBySide";
import { Stage3Finale } from "./components/Stage3Finale";

export type AkibaruReelProps = {
  enableSfx: boolean;
  hasTelegramLiveVideo: boolean;
};

export const AkibaruReel: React.FC<AkibaruReelProps> = ({
  enableSfx,
  hasTelegramLiveVideo,
}) => {
  const stage3Start = STAGE1_FRAMES + SCENARIO_FRAMES * SCENARIOS.length;

  return (
    <AbsoluteFill style={{ backgroundColor: COLORS.bg }}>
      {/* STAGE 1: AKIBARU OVERVIEW (12s / 360f) */}
      <Sequence from={0} durationInFrames={STAGE1_FRAMES}>
        <Stage1Overview />
      </Sequence>

      {enableSfx && (
        <Sequence from={165} durationInFrames={15}>
          <Audio src={staticFile("sfx/transition-click.wav")} volume={0.25} />
        </Sequence>
      )}

      {/* STAGE 2: 4 SCENARIOS (23s / 690f each = 92s) */}
      {SCENARIOS.map((scenario, idx) => {
        const scenarioStart = STAGE1_FRAMES + idx * SCENARIO_FRAMES;
        const beatAStart = scenarioStart;
        const beatBStart = beatAStart + BEAT_A_FRAMES;
        const beatCStart = beatBStart + BEAT_B_FRAMES;

        return (
          <React.Fragment key={scenario.id}>
            {/* Beat A: The Problem (3s / 90f) */}
            <Sequence from={beatAStart} durationInFrames={BEAT_A_FRAMES}>
              <BeatAProblem scenario={scenario} />
            </Sequence>

            {/* Beat B: Multi-Pane Under the Hood RED Run (12s / 360f) */}
            <Sequence from={beatBStart} durationInFrames={BEAT_B_FRAMES}>
              <BeatBMultiPane
                scenario={scenario}
                scenarioIndex={idx}
                hasTelegramLiveVideo={hasTelegramLiveVideo}
              />
            </Sequence>

            {/* Beat C: 2x Speed Side-by-Side RED vs GREEN (8s / 240f) */}
            <Sequence from={beatCStart} durationInFrames={BEAT_C_FRAMES}>
              <BeatCSideBySide scenario={scenario} />
            </Sequence>

            {/* Subtle Apple-Style UI SFX for SFX version */}
            {enableSfx && (
              <>
                <Sequence from={beatAStart} durationInFrames={15}>
                  <Audio
                    src={staticFile("sfx/transition-click.wav")}
                    volume={0.24}
                  />
                </Sequence>
                <Sequence from={beatBStart} durationInFrames={15}>
                  <Audio
                    src={staticFile("sfx/transition-click.wav")}
                    volume={0.22}
                  />
                </Sequence>
                <Sequence from={beatBStart + 165} durationInFrames={30}>
                  <Audio src={staticFile("sfx/red-alert.wav")} volume={0.28} />
                </Sequence>
                <Sequence from={beatCStart} durationInFrames={15}>
                  <Audio
                    src={staticFile("sfx/transition-click.wav")}
                    volume={0.22}
                  />
                </Sequence>
                <Sequence from={beatCStart + 125} durationInFrames={35}>
                  <Audio
                    src={staticFile("sfx/green-chime.wav")}
                    volume={0.3}
                  />
                </Sequence>
              </>
            )}
          </React.Fragment>
        );
      })}

      {/* STAGE 3: FINALE (6s / 180f) */}
      <Sequence from={stage3Start} durationInFrames={STAGE3_FRAMES}>
        <Stage3Finale />
      </Sequence>

      {enableSfx && (
        <Sequence from={stage3Start} durationInFrames={60}>
          <Audio src={staticFile("sfx/finale-chord.wav")} volume={0.32} />
        </Sequence>
      )}
    </AbsoluteFill>
  );
};
