import fs from "node:fs";
import path from "node:path";

const SAMPLE_RATE = 44100;
const OUT_DIR = path.resolve(import.meta.dirname, "../public/sfx");
fs.mkdirSync(OUT_DIR, { recursive: true });

function writeWav(filename, samples) {
  const numSamples = samples.length;
  const buffer = Buffer.alloc(44 + numSamples * 2);

  buffer.write("RIFF", 0);
  buffer.writeUInt32LE(36 + numSamples * 2, 4);
  buffer.write("WAVE", 8);
  buffer.write("fmt ", 12);
  buffer.writeUInt32LE(16, 16); // PCM chunk size
  buffer.writeUInt16LE(1, 20); // PCM format
  buffer.writeUInt16LE(1, 22); // Mono
  buffer.writeUInt32LE(SAMPLE_RATE, 24);
  buffer.writeUInt32LE(SAMPLE_RATE * 2, 28); // Byte rate
  buffer.writeUInt16LE(2, 32); // Block align
  buffer.writeUInt16LE(16, 34); // Bits per sample
  buffer.write("data", 36);
  buffer.writeUInt32LE(numSamples * 2, 40);

  for (let i = 0; i < numSamples; i++) {
    const clamped = Math.max(-1, Math.min(1, samples[i]));
    buffer.writeInt16LE(Math.round(clamped * 32767), 44 + i * 2);
  }

  const outPath = path.join(OUT_DIR, filename);
  fs.writeFileSync(outPath, buffer);
  console.log(`Generated ${outPath} (${numSamples} samples)`);
}

function makeTransitionClick() {
  const duration = 0.09;
  const n = Math.floor(SAMPLE_RATE * duration);
  const samples = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    const t = i / SAMPLE_RATE;
    const env = Math.exp(-t * 58) * Math.min(1, t / 0.003);
    const freq = 920 * Math.exp(-t * 14) + 320;
    samples[i] =
      (0.55 * Math.sin(2 * Math.PI * freq * t) +
        0.25 * Math.sin(2 * Math.PI * freq * 1.5 * t)) *
      env;
  }
  return samples;
}

function makeRedAlert() {
  const duration = 0.42;
  const n = Math.floor(SAMPLE_RATE * duration);
  const samples = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    const t = i / SAMPLE_RATE;
    // Two soft muted pulses at t=0 and t=0.14s
    const p1 =
      t < 0.14
        ? Math.sin(Math.PI * Math.min(1, t / 0.012)) * Math.exp(-t * 18)
        : 0;
    const t2 = t - 0.14;
    const p2 =
      t2 >= 0
        ? Math.sin(Math.PI * Math.min(1, t2 / 0.012)) * Math.exp(-t2 * 12)
        : 0;

    const tone1 =
      0.5 * Math.sin(2 * Math.PI * 349.23 * t) + // F4
      0.3 * Math.sin(2 * Math.PI * 311.13 * t); // Eb4 subtle tension
    const tone2 =
      0.5 * Math.sin(2 * Math.PI * 293.66 * t) + // D4
      0.3 * Math.sin(2 * Math.PI * 220.0 * t); // A3

    samples[i] = tone1 * p1 * 0.65 + tone2 * p2 * 0.7;
  }
  return samples;
}

function makeGreenChime() {
  const duration = 0.65;
  const n = Math.floor(SAMPLE_RATE * duration);
  const samples = new Float32Array(n);
  // Crisp Apple-like ascending fifth + octave bell (C5 -> G5 -> C6)
  const notes = [
    { freq: 523.25, start: 0.0, gain: 0.42 },
    { freq: 659.25, start: 0.055, gain: 0.36 },
    { freq: 783.99, start: 0.11, gain: 0.34 },
    { freq: 1046.5, start: 0.165, gain: 0.28 },
  ];
  for (let i = 0; i < n; i++) {
    const t = i / SAMPLE_RATE;
    let sum = 0;
    for (const note of notes) {
      const dt = t - note.start;
      if (dt < 0) continue;
      const env = Math.min(1, dt / 0.008) * Math.exp(-dt * 7.5);
      sum +=
        note.gain *
        env *
        (0.75 * Math.sin(2 * Math.PI * note.freq * dt) +
          0.25 * Math.sin(2 * Math.PI * note.freq * 2 * dt));
    }
    samples[i] = sum * 0.75;
  }
  return samples;
}

function makeFinaleChord() {
  const duration = 1.1;
  const n = Math.floor(SAMPLE_RATE * duration);
  const samples = new Float32Array(n);
  const freqs = [261.63, 329.63, 392.0, 493.88, 587.33]; // Cmaj9
  for (let i = 0; i < n; i++) {
    const t = i / SAMPLE_RATE;
    let sum = 0;
    freqs.forEach((f, idx) => {
      const dt = t - idx * 0.04;
      if (dt < 0) return;
      const env = Math.min(1, dt / 0.025) * Math.exp(-dt * 3.6);
      sum += (0.28 / Math.sqrt(idx + 1)) * env * Math.sin(2 * Math.PI * f * dt);
    });
    samples[i] = sum;
  }
  return samples;
}

writeWav("transition-click.wav", makeTransitionClick());
writeWav("red-alert.wav", makeRedAlert());
writeWav("green-chime.wav", makeGreenChime());
writeWav("finale-chord.wav", makeFinaleChord());
