import type { E2EConfig } from 'e2e';
import { mobile } from '@e2e-dev/mobile';

// Locator-only suite: no AI model, no agent.* steps. Every check reads what really happened
// (files, fake-server logs, the host's outbox log, the phone's screen).
//
// Device: a booted iOS simulator. Override with E2E_IOS_DEVICE="iPhone 17" (name as `npx agent-device devices` lists it).
export default {
  tests: 'tests/**/*.e2e.ts',
  targets: [
    {
      name: 'iphone',
      engine: mobile({ platform: 'ios', device: process.env.E2E_IOS_DEVICE ?? 'iPhone 17 Pro' }),
      app: {
        bundleId: 'com.akibaru.ios',
        appPath: '../iOSClient/build/DerivedData/Build/Products/Debug-iphonesimulator/Akibaru.app',
      },
    },
  ],
  // One simulator, one host on fixed test ports: run one test at a time.
  workers: 1,
  // N2 waits for two unanswered approvals to time out (2 x 15 s) and teardown waits for pending ones.
  timeout: 180_000,
  actionTimeout: 30_000,
  assertionTimeout: 10_000,
  retries: 0,
  trace: 'retain-on-failure',
  video: 'off',
} satisfies E2EConfig;
