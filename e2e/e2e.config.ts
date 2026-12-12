import { existsSync } from 'node:fs';
import { resolve } from 'node:path';
import { defineConfig } from 'e2e';
import { mobile } from '@e2e-dev/mobile';

const DEFAULT_APP_CANDIDATES = [
  process.env.AKIBARU_IOS_APP_PATH,
  '/tmp/akibaru-ios-build/Build/Products/Debug-iphonesimulator/Akibaru.app',
  resolve(
    import.meta.dirname,
    '../iOSClient/build/Build/Products/Debug-iphonesimulator/Akibaru.app',
  ),
  resolve(
    import.meta.dirname,
    '../iOSClient/DerivedData/Build/Products/Debug-iphonesimulator/Akibaru.app',
  ),
].filter((p): p is string => Boolean(p));

const resolvedAppPath =
  DEFAULT_APP_CANDIDATES.find((candidate) => existsSync(candidate)) ??
  DEFAULT_APP_CANDIDATES[0];

export default defineConfig({
  projectId: 'akibaru-e2e',
  tests: 'tests/**/*.e2e.ts',
  workers: 1,
  timeout: 90_000,
  launchTimeout: 60_000,
  actionTimeout: 15_000,
  assertionTimeout: 10_000,
  retries: 0,
  video: 'retain-on-failure',
  trace: 'retain-on-failure',
  targets: [
    {
      name: 'ios',
      engine: mobile({
        platform: 'ios',
        device: process.env.AKIBARU_IOS_DEVICE ?? 'iPhone 17 Pro',
        videoTouches: true,
      }),
      app: {
        bundleId: 'com.akibaru.ios',
        appPath: resolvedAppPath,
      },
    },
  ],
});
