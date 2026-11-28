/**
 * Process bridge for the native Windows helper.
 *
 * Protocol is a pair of small UTF-8 JSON files:
 *   state.json  (Host -> helper)  pending completion count and popup queue
 *   status.json (helper -> Host)  main-window visibility and helper liveness
 *
 * A file bridge avoids named pipes (restricted in some sandboxes) and lets the
 * helper be a plain Windows PowerShell process with a WinForms message loop.
 */

import { spawn } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, renameSync, unlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const SCRIPT_PATH = fileURLToPath(new URL('./tray-helper.ps1', import.meta.url));
const RESTART_DELAY_MS = 1500;
const MAX_RESTARTS = 20;

function powershellPath() {
  const root = process.env.SystemRoot || process.env.WINDIR || 'C:\\Windows';
  return join(root, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
}

function stateDirectory() {
  const base = process.env.LOCALAPPDATA || process.env.DSH_HOME || tmpdir();
  return join(base, 'dsh-session-completion-alert');
}

function writeAtomic(file, text) {
  const temporary = `${file}.tmp-${process.pid}-${Date.now()}`;
  writeFileSync(temporary, text, 'utf8');
  try {
    renameSync(temporary, file);
  } catch {
    writeFileSync(file, text, 'utf8');
    try {
      unlinkSync(temporary);
    } catch {
      // Best effort cleanup only.
    }
  }
}

export class TrayHelper {
  constructor(logger) {
    this.logger = logger;
    this.directory = stateDirectory();
    this.statePath = join(this.directory, 'state.json');
    this.statusPath = join(this.directory, 'status.json');
    this.child = null;
    this.stopping = false;
    this.restarts = 0;
    this.restartTimer = null;
    this.lastError = null;
  }

  /** Create the shared directory and an initial empty state before spawning. */
  prepare(initialState) {
    mkdirSync(this.directory, { recursive: true });
    writeAtomic(this.statePath, JSON.stringify(initialState, null, 2));
  }

  /** Write the latest Host state for the helper to poll. */
  publish(state) {
    try {
      writeAtomic(this.statePath, JSON.stringify(state, null, 2));
      return true;
    } catch (error) {
      this.lastError = error instanceof Error ? error.message : String(error);
      this.logger?.warn?.('session-completion-alert: could not write helper state', error);
      return false;
    }
  }

  /** Read the helper's latest visibility snapshot; null when unavailable. */
  readStatus() {
    try {
      if (!existsSync(this.statusPath)) return null;
      const value = JSON.parse(readFileSync(this.statusPath, 'utf8'));
      if (!value || typeof value !== 'object') return null;
      if (this.child !== null && value.helperPid === this.child.pid && this.child.exitCode === null) {
        this.restarts = 0;
      }
      return value;
    } catch {
      return null;
    }
  }

  /** True when the helper process is currently alive. */
  get running() {
    return this.child !== null && this.child.exitCode === null && !this.child.killed;
  }

  start() {
    if (process.platform !== 'win32') return false;
    if (this.running) return true;
    this.stopping = false;
    this.killStaleHelper();
    this.spawnHelper();
    return true;
  }

  /** A previous plugin generation can leave its helper behind; take the slot. */
  killStaleHelper() {
    const status = this.readStatus();
    const pid = Number(status?.helperPid);
    if (!Number.isInteger(pid) || pid <= 0 || pid === process.pid) return;
    try {
      process.kill(pid);
    } catch {
      // The stale helper already exited.
    }
  }

  spawnHelper() {
    this.lastError = null;
    const child = spawn(
      powershellPath(),
      [
        '-NoLogo',
        '-NoProfile',
        '-NonInteractive',
        '-STA',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        SCRIPT_PATH
      ],
      {
        windowsHide: true,
        stdio: ['ignore', 'ignore', 'ignore'],
        env: {
          ...process.env,
          DSH_ALERT_STATE: this.statePath,
          DSH_ALERT_STATUS: this.statusPath,
          DSH_ALERT_PARENT_PID: String(process.pid)
        }
      }
    );
    this.child = child;
    child.once('error', (error) => {
      this.lastError = error instanceof Error ? error.message : String(error);
    });
    child.once('exit', (code, signal) => {
      if (this.child === child) this.child = null;
      if (this.stopping) return;
      this.lastError = `helper exited (${String(code)}/${String(signal)})`;
      if (this.restarts >= MAX_RESTARTS) {
        this.logger?.warn?.('session-completion-alert: native helper keeps exiting; giving up');
        return;
      }
      this.restarts += 1;
      this.restartTimer = setTimeout(() => {
        this.restartTimer = null;
        if (!this.stopping) this.spawnHelper();
      }, RESTART_DELAY_MS);
      this.restartTimer.unref?.();
    });
  }

  stop() {
    this.stopping = true;
    if (this.restartTimer !== null) {
      clearTimeout(this.restartTimer);
      this.restartTimer = null;
    }
    const child = this.child;
    this.child = null;
    if (child === null) return;
    // Give the helper one poll to publish count 0 and clear the taskbar overlay.
    setTimeout(() => {
      try {
        child.kill();
      } catch {
        // The process may already be gone.
      }
    }, 700).unref?.();
  }
}

export const __test = { stateDirectory, writeAtomic };
