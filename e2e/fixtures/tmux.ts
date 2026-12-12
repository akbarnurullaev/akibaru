import { spawnSync } from 'node:child_process';

/** True when tmux has a session with exactly this name. */
export function tmuxHasSession(name: string): boolean {
  return spawnSync('tmux', ['has-session', '-t', `=${name}`], { stdio: 'ignore' }).status === 0;
}

export function tmuxKillSession(name: string): void {
  if (tmuxHasSession(name)) spawnSync('tmux', ['kill-session', '-t', `=${name}`], { stdio: 'ignore' });
}
