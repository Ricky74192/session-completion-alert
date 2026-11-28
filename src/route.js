/** Same-origin JSON bridge for status and installed smoke checks. */

export const ALERT_ROUTE = '/dsh-session-completion-alert/api';

const MAX_BODY_BYTES = 4096;

function compactError(error) {
  const text = error && typeof error.message === 'string' ? error.message : String(error);
  return text.replace(/\s+/gu, ' ').trim().slice(0, 500) || 'unknown error';
}

function writeJson(response, status, payload) {
  if (response.writableEnded || response.destroyed) return;
  const body = JSON.stringify(payload);
  response.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'cache-control': 'no-store',
    'content-length': Buffer.byteLength(body)
  });
  response.end(body);
}

async function readBody(request) {
  const chunks = [];
  let size = 0;
  for await (const chunk of request) {
    size += chunk.length;
    if (size > MAX_BODY_BYTES) {
      const error = new Error('request body too large');
      error.statusCode = 413;
      throw error;
    }
    chunks.push(chunk);
  }
  return Buffer.concat(chunks).toString('utf8');
}

async function requestOf(request) {
  if (request.method === 'GET' || request.method === 'HEAD') return { action: 'status' };
  if (request.method !== 'POST') {
    const error = new Error(`method ${request.method || 'unknown'} is not allowed`);
    error.statusCode = 405;
    throw error;
  }
  const contentType = String(request.headers['content-type'] || '').toLowerCase();
  if (!contentType.startsWith('application/json')) {
    const error = new Error('content-type must be application/json');
    error.statusCode = 415;
    throw error;
  }
  const raw = await readBody(request);
  if (!raw.trim()) return { action: 'status' };
  let value;
  try {
    value = JSON.parse(raw);
  } catch {
    const error = new Error('request body must be JSON');
    error.statusCode = 400;
    throw error;
  }
  if (!value || typeof value !== 'object' || Array.isArray(value)) {
    const error = new Error('request body must be a JSON object');
    error.statusCode = 400;
    throw error;
  }
  if (!['status', 'test', 'clear'].includes(value.action)) {
    const error = new Error('action must be status, test, or clear');
    error.statusCode = 400;
    throw error;
  }
  return {
    action: value.action,
    count: value.count,
    title: value.title
  };
}

/**
 * Register the status/smoke route.
 *
 * @param {import('@deepseek-ai/cordis').Context & { webServer: any }} ctx
 * @param {import('./alert-service.js').CompletionAlertService} service
 * @returns {() => void}
 */
export function applyAlertRoute(ctx, service) {
  const handler = async (request, response) => {
    try {
      const origin = request.headers.origin;
      if (origin !== undefined && origin !== 'dsh-app://app' && origin !== ctx.webServer.getOrigin()) {
        writeJson(response, 403, { ok: false, error: 'origin is not allowed' });
        return;
      }
      const input = await requestOf(request);
      if (input.action === 'test') {
        writeJson(response, 200, service.simulate({ count: input.count, title: input.title }));
        return;
      }
      if (input.action === 'clear') {
        writeJson(response, 200, service.clear());
        return;
      }
      writeJson(response, 200, service.snapshot());
    } catch (error) {
      const status = Number(error && error.statusCode) || 500;
      writeJson(response, status, { ok: false, error: compactError(error) });
    }
  };

  return ctx.webServer.register({
    kind: 'exact',
    path: ALERT_ROUTE,
    handler
  });
}
