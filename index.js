/**
 * Host half of the session-completion-alert bundle.
 *
 * Watches committed `turn/end` events for user-facing conversations, then hands
 * completion facts to a small Windows helper that owns the native popup and the
 * taskbar-button dot. The helper exists because the Host is a child process of
 * the Electron main process and cannot reach Electron's window APIs directly.
 */

import { applyAlertRoute } from './src/route.js';
import { CompletionAlertService } from './src/alert-service.js';

export const inject = ['webServer', 'timer'];

export function apply(ctx) {
  const service = new CompletionAlertService(ctx);
  ctx.effect(() => service.start(), 'session-completion-alert: native helper');
  ctx.on('session/event', (session, event) => {
    service.onSessionEvent(session, event);
  });
  ctx.effect(() => applyAlertRoute(ctx, service), 'session-completion-alert: status route');
}
