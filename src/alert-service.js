/**
 * Completion tracking and the Host-side state machine.
 *
 * A "completed conversation" is a committed `turn/end` whose reason is
 * `completed` on a non-subagent Session. The count drives the taskbar-button
 * dot: distinct user-facing Sessions that completed while the window was
 * minimized. Restoring the window acknowledges and clears it. The popup queue
 * is independent of that count so every completion is seen.
 */

import { TrayHelper } from './tray-helper.js';

const MAX_POPUPS = 20;
const MAX_TITLE_CHARS = 120;

function trimTitle(value) {
  const text = typeof value === 'string' ? value.replace(/\s+/gu, ' ').trim() : '';
  if (text.length <= MAX_TITLE_CHARS) return text;
  return `${text.slice(0, MAX_TITLE_CHARS - 1)}…`;
}

function firstUserText(session) {
  try {
    for (const event of session.snapshotEvents()) {
      if (event.type !== 'user/message') continue;
      const blocks = Array.isArray(event.data?.content) ? event.data.content : [];
      const text = blocks
        .filter((block) => block && block.type === 'text' && typeof block.text === 'string')
        .map((block) => block.text)
        .join(' ')
        .trim();
      if (text) return trimTitle(text);
    }
  } catch {
    // A session can be disposing while the event is delivered.
  }
  return '';
}

function sessionTitle(ctx, session) {
  try {
    const titleService = ctx.get('sessionTitle');
    const snapshot = titleService?.get?.(session);
    const title = trimTitle(snapshot?.title);
    if (title) return title;
  } catch {
    // Title generation is optional; fall through to the first prompt.
  }
  return firstUserText(session);
}

function statePayload(count, popups) {
  return {
    version: 1,
    count: Math.max(0, Math.min(999, count)),
    popups,
    hint: '对话已完成 · 点击回到应用',
    updatedAt: Date.now()
  };
}

export class CompletionAlertService {
  constructor(ctx) {
    this.ctx = ctx;
    this.helper = new TrayHelper(ctx.logger ?? console);
    this.pendingSessions = new Set();
    this.popups = [];
    this.nextPopupId = 1;
    this.lastWindowVisible = true;
    this.timerDispose = null;
    this.started = false;
  }

  start() {
    if (this.started) return () => {};
    this.started = true;
    this.helper.prepare(statePayload(0, []));
    this.helper.start();
    this.timerDispose = this.ctx.timer.interval(() => this.pollStatus(), 800);
    return () => {
      this.started = false;
      if (this.timerDispose !== null) {
        this.timerDispose();
        this.timerDispose = null;
      }
      this.helper.publish(statePayload(0, []));
      this.helper.stop();
    };
  }

  onSessionEvent(session, event) {
    if (!event || event.type !== 'turn/end') return;
    if (event.data?.reason?.kind !== 'completed') return;
    if (session?.header?.origin === 'subagent') return;

    const status = this.helper.readStatus();
    const windowVisible = status?.windowVisible;
    this.lastWindowVisible = typeof windowVisible === 'boolean' ? windowVisible : this.lastWindowVisible;

    if (this.lastWindowVisible === false) {
      this.pendingSessions.add(String(session.id));
    }

    const title = sessionTitle(this.ctx, session);
    this.pushPopup(title || '对话任务已完成');
    this.publishState();
  }

  pushPopup(title) {
    this.popups.push({
      id: this.nextPopupId++,
      title,
      body: '对话已完成',
      createdAt: Date.now()
    });
    if (this.popups.length > MAX_POPUPS) this.popups.splice(0, this.popups.length - MAX_POPUPS);
  }

  publishState() {
    this.helper.publish(statePayload(this.pendingSessions.size, this.popups.slice(-MAX_POPUPS)));
  }

  pollStatus() {
    const status = this.helper.readStatus();
    if (status === null) return;
    if (typeof status.windowVisible !== 'boolean') return;
    if (status.windowVisible && !this.lastWindowVisible) {
      this.pendingSessions.clear();
      this.publishState();
    }
    this.lastWindowVisible = status.windowVisible;
  }

  /** Route-facing snapshot used by the smoke route and tests. */
  snapshot() {
    return {
      ok: true,
      count: this.pendingSessions.size,
      popups: this.popups.slice(-MAX_POPUPS),
      windowVisible: this.lastWindowVisible,
      helper: {
        running: this.helper.running,
        lastError: this.helper.lastError,
        statePath: this.helper.statePath,
        statusPath: this.helper.statusPath
      },
      status: this.helper.readStatus()
    };
  }

  /** Synthetic completion used by the installed smoke route and visual checks. */
  simulate({ count = 0, title = '测试对话' } = {}) {
    const amount = Math.max(0, Math.min(99, Math.trunc(Number(count) || 0)));
    for (let index = 0; index < amount; index += 1) {
      this.pendingSessions.add(`simulated-${Date.now()}-${index}`);
    }
    if (amount === 0 && this.pendingSessions.size === 0) {
      this.pendingSessions.add(`simulated-${Date.now()}`);
    }
    this.pushPopup(trimTitle(title) || '测试对话');
    this.publishState();
    return this.snapshot();
  }

  /** Clear the badge and popup queue without touching the helper process. */
  clear() {
    this.pendingSessions.clear();
    this.popups = [];
    this.publishState();
    return this.snapshot();
  }
}

export const __test = { sessionTitle, firstUserText, statePayload, trimTitle };
