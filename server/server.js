#!/usr/bin/env node
// Jarvis server: запускает Codex CLI (подписка ChatGPT) и Claude Code (подписка Claude)
// по запросам с iPhone и Apple Watch. Без внешних зависимостей, Node 20+.
//
// Режимы:
//   engine=codex  mode=chat  — разговор через Codex без доступа к файлам
//   engine=claude mode=chat  — разговор через Claude без инструментов
//   engine=codex  mode=code  — Codex правит проект в PROJECTS_DIR/<project>
//   engine=claude mode=code  — Claude Code правит проект в PROJECTS_DIR/<project>
//
// Долгие задачи: POST /api/send возвращает jobId, клиент опрашивает
// GET /api/jobs/:id?wait=25 (long-poll), пока status не станет done/error.

'use strict';

const http = require('node:http');
const fs = require('node:fs');
const fsp = require('node:fs/promises');
const path = require('node:path');
const os = require('node:os');
const crypto = require('node:crypto');
const { spawn, execFile } = require('node:child_process');

const VERSION = '1.0.0';
const HOME = os.homedir();
const PORT = Number(process.env.PORT || 8787);
const HOST = process.env.HOST || '127.0.0.1';
const TOKEN = process.env.JARVIS_TOKEN || '';
const DATA_DIR = process.env.DATA_DIR || path.join(HOME, '.jarvis');
const PROJECTS_DIR = process.env.PROJECTS_DIR || path.join(HOME, 'projects');
const CHAT_DIR = path.join(DATA_DIR, 'chat-workdir');
const CONV_DIR = path.join(DATA_DIR, 'conversations');
const JOB_TIMEOUT_MS = Number(process.env.JOB_TIMEOUT_MIN || 30) * 60_000;
const MAX_PARALLEL = Number(process.env.MAX_PARALLEL || 2);
const CODEX_BIN = process.env.CODEX_BIN || 'codex';
const CLAUDE_BIN = process.env.CLAUDE_BIN || 'claude';
// Песочница Codex в режиме кода: workspace-write (+сеть) или danger-full-access.
const CODEX_CODE_SANDBOX = process.env.CODEX_CODE_SANDBOX || 'workspace-write';
// Claude Code в режиме кода: bypassPermissions (без вопросов) или acceptEdits (без Bash).
const CLAUDE_CODE_PERMISSION = process.env.CLAUDE_CODE_PERMISSION || 'bypassPermissions';

if (!TOKEN || TOKEN.length < 24) {
  console.error('JARVIS_TOKEN не задан или короче 24 символов');
  process.exit(1);
}

for (const dir of [DATA_DIR, PROJECTS_DIR, CHAT_DIR, CONV_DIR]) fs.mkdirSync(dir, { recursive: true });

const PERSONA = [
  'Ты — Джарвис, личный ассистент пользователя. Отвечай на языке пользователя (обычно русский),',
  'по делу, дружелюбно, без лишней воды.',
].join(' ');
const BRIEF = [
  'Ответ будет показан на Apple Watch и, возможно, озвучен:',
  'не больше 2–4 коротких предложений, без таблиц, без блоков кода и без markdown-разметки.',
].join(' ');
const CODE_RULES = [
  'Ты работаешь в git-репозитории проекта пользователя на его сервере, пользователь пишет с телефона или часов',
  'и не видит терминал. Делай задачу сам до конца, не задавай уточняющих вопросов без крайней необходимости.',
  'После изменений сделай git commit с понятным сообщением (push только если пользователь попросил).',
  'В конце коротко отчитайся: что сделано, какие файлы изменены, что проверить.',
].join(' ');

// ---------------------------------------------------------------- utils

const log = (...a) => console.log(new Date().toISOString(), ...a);
const newId = () => crypto.randomBytes(9).toString('base64url');

function safeEqual(a, b) {
  const ba = Buffer.from(String(a));
  const bb = Buffer.from(String(b));
  return ba.length === bb.length && crypto.timingSafeEqual(ba, bb);
}

function validProjectName(name) {
  return typeof name === 'string' && /^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/.test(name);
}

function run(cmd, args, opts = {}) {
  return new Promise((resolve) => {
    execFile(cmd, args, { timeout: 120_000, maxBuffer: 8 << 20, ...opts }, (err, stdout, stderr) => {
      resolve({ code: err ? (err.code ?? 1) : 0, stdout: String(stdout), stderr: String(stderr) });
    });
  });
}

function clip(text, max) {
  if (!text) return '';
  return text.length > max ? text.slice(0, max) + `\n…(обрезано, всего ${text.length} символов)` : text;
}

// ---------------------------------------------------------------- conversations

const conversations = new Map();

function loadConversations() {
  for (const file of fs.readdirSync(CONV_DIR)) {
    if (!file.endsWith('.json')) continue;
    try {
      const c = JSON.parse(fs.readFileSync(path.join(CONV_DIR, file), 'utf8'));
      c.busy = false;
      conversations.set(c.id, c);
    } catch (e) {
      log('Не удалось прочитать', file, e.message);
    }
  }
  log(`Загружено диалогов: ${conversations.size}`);
}

async function saveConversation(c) {
  const { busy, ...data } = c;
  const tmp = path.join(CONV_DIR, `${c.id}.json.tmp`);
  await fsp.writeFile(tmp, JSON.stringify(data, null, 1));
  await fsp.rename(tmp, path.join(CONV_DIR, `${c.id}.json`));
}

function summary(c) {
  const last = c.messages[c.messages.length - 1];
  return {
    id: c.id, title: c.title, engine: c.engine, mode: c.mode, project: c.project || null,
    createdAt: c.createdAt, updatedAt: c.updatedAt, busy: !!c.busy,
    lastMessage: last ? clip(last.text, 160) : '',
  };
}

// ---------------------------------------------------------------- jobs

const jobs = new Map();
const queue = [];
let running = 0;

function publicJob(j) {
  return {
    id: j.id, conversationId: j.conversationId, status: j.status,
    reply: j.reply, error: j.error, progress: j.progress.slice(-30), progressCount: j.progressCount,
    startedAt: j.startedAt, finishedAt: j.finishedAt,
  };
}

function notify(job) {
  const waiters = job.waiters.splice(0);
  for (const w of waiters) w();
}

function addProgress(job, text) {
  if (!text) return;
  job.progress.push(clip(text.replace(/\s+/g, ' ').trim(), 200));
  job.progressCount++;
  if (job.progress.length > 200) job.progress.splice(0, job.progress.length - 200);
  notify(job);
}

function pump() {
  while (running < MAX_PARALLEL && queue.length) {
    const job = queue.shift();
    running++;
    execute(job).finally(() => { running--; pump(); });
  }
}

async function execute(job) {
  const conv = conversations.get(job.conversationId);
  job.status = 'running';
  job.startedAt = new Date().toISOString();
  notify(job);
  try {
    const out = conv.engine === 'codex' ? await runCodex(job, conv) : await runClaude(job, conv);
    if (out.sessionId) conv.sessionId = out.sessionId;
    job.reply = (out.reply || '').trim() || '(пустой ответ)';
    job.status = 'done';
    conv.messages.push({ role: 'assistant', text: job.reply, at: new Date().toISOString(), jobId: job.id });
  } catch (e) {
    job.status = 'error';
    job.error = e.message || String(e);
    conv.messages.push({ role: 'error', text: job.error, at: new Date().toISOString(), jobId: job.id });
    log(`job ${job.id} error:`, job.error);
  } finally {
    job.finishedAt = new Date().toISOString();
    conv.busy = false;
    conv.updatedAt = job.finishedAt;
    await saveConversation(conv).catch((e) => log('save error', e.message));
    notify(job);
    setTimeout(() => jobs.delete(job.id), 6 * 3600_000).unref();
  }
}

function spawnCli(job, bin, args, cwd, onLine) {
  return new Promise((resolve, reject) => {
    const child = spawn(bin, args, {
      cwd,
      env: { ...process.env, NO_COLOR: '1', CI: '1' },
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    job.child = child;
    let buf = '';
    let stderr = '';
    const timer = setTimeout(() => {
      addProgress(job, '⏱ Превышено время, задача остановлена');
      child.kill('SIGTERM');
    }, JOB_TIMEOUT_MS);
    child.stdout.on('data', (d) => {
      buf += d;
      let i;
      while ((i = buf.indexOf('\n')) >= 0) {
        const line = buf.slice(0, i).trim();
        buf = buf.slice(i + 1);
        if (line) onLine(line);
      }
    });
    child.stderr.on('data', (d) => { stderr = (stderr + d).slice(-8000); });
    child.on('error', (e) => { clearTimeout(timer); reject(new Error(`Не удалось запустить ${bin}: ${e.message}`)); });
    child.on('close', (code, signal) => {
      clearTimeout(timer);
      job.child = null;
      if (buf.trim()) onLine(buf.trim());
      resolve({ code, signal, stderr });
    });
  });
}

function explainFailure(engine, res) {
  const err = res.stderr.trim();
  if (/login|log in|auth|unauthori[sz]ed|401|credential|api key/i.test(err)) {
    return `${engine}: нужен вход в аккаунт на сервере (${engine === 'codex' ? 'codex login --device-auth' : 'claude setup-token'}).\n${clip(err, 600)}`;
  }
  if (/rate.?limit|usage limit|quota|429|limit reached/i.test(err)) {
    return `${engine}: лимит подписки исчерпан, попробуй позже.\n${clip(err, 400)}`;
  }
  if (res.signal) return `${engine}: задача остановлена (${res.signal})`;
  return `${engine} завершился с кодом ${res.code}.\n${clip(err, 1200)}`;
}

function buildPrompt(job, conv, firstTurn) {
  const parts = [];
  if (firstTurn) parts.push(conv.mode === 'code' ? `${PERSONA} ${CODE_RULES}` : PERSONA);
  if (job.brief) parts.push(BRIEF);
  if (parts.length) return `${parts.join('\n')}\n\nЗапрос пользователя:\n${job.text}`;
  return job.text;
}

// ---- Codex (подписка ChatGPT через `codex login`)

async function runCodex(job, conv) {
  const cwd = conv.mode === 'code' ? path.join(PROJECTS_DIR, conv.project) : CHAT_DIR;
  const lastFile = path.join(os.tmpdir(), `jarvis-codex-${job.id}.txt`);
  const args = ['exec', '--json', '--skip-git-repo-check', '-o', lastFile];
  if (conv.mode === 'code') {
    args.push('-s', CODEX_CODE_SANDBOX);
    if (CODEX_CODE_SANDBOX === 'workspace-write') args.push('-c', 'sandbox_workspace_write.network_access=true');
  } else {
    args.push('-s', 'read-only');
  }
  const prompt = buildPrompt(job, conv, !conv.sessionId);
  if (conv.sessionId) args.push('resume', conv.sessionId, prompt);
  else args.push(prompt);

  let sessionId = null;
  let lastText = '';
  const res = await spawnCli(job, CODEX_BIN, args, cwd, (line) => {
    let ev;
    try { ev = JSON.parse(line); } catch { return; }
    if (ev.type === 'thread.started' && ev.thread_id) sessionId = ev.thread_id;
    const item = ev.item;
    if (!item) {
      if (ev.type === 'error' && ev.message) addProgress(job, `⚠️ ${ev.message}`);
      return;
    }
    if (ev.type === 'item.started' && item.type === 'command_execution') addProgress(job, `▶ ${item.command}`);
    if (ev.type === 'item.completed') {
      if (item.type === 'agent_message') lastText = item.text || lastText;
      else if (item.type === 'reasoning' && item.text) addProgress(job, `💭 ${item.text}`);
      else if (item.type === 'file_change') addProgress(job, `✎ ${(item.changes || []).map((c) => `${c.kind} ${c.path}`).join(', ')}`);
      else if (item.type === 'mcp_tool_call') addProgress(job, `🔧 ${item.server}.${item.tool}`);
      else if (item.type === 'web_search') addProgress(job, `🔎 ${item.query}`);
    }
  });
  let reply = lastText;
  try { reply = (await fsp.readFile(lastFile, 'utf8')) || reply; } catch { /* нет файла */ }
  fsp.unlink(lastFile).catch(() => {});
  if (res.code !== 0 && !reply) throw new Error(explainFailure('codex', res));
  return { reply, sessionId: sessionId || conv.sessionId };
}

// ---- Claude Code (подписка Claude через `claude setup-token` / CLAUDE_CODE_OAUTH_TOKEN)

async function runClaude(job, conv) {
  const cwd = conv.mode === 'code' ? path.join(PROJECTS_DIR, conv.project) : CHAT_DIR;
  const args = ['-p', buildPrompt(job, conv, !conv.sessionId), '--output-format', 'stream-json', '--verbose'];
  if (conv.mode === 'code') args.push('--permission-mode', CLAUDE_CODE_PERMISSION);
  else args.push('--tools', '');
  if (conv.sessionId) args.push('--resume', conv.sessionId);

  let sessionId = null;
  let reply = '';
  let isError = false;
  const res = await spawnCli(job, CLAUDE_BIN, args, cwd, (line) => {
    let ev;
    try { ev = JSON.parse(line); } catch { return; }
    if (ev.session_id) sessionId = ev.session_id;
    if (ev.type === 'assistant' && ev.message && Array.isArray(ev.message.content)) {
      for (const block of ev.message.content) {
        if (block.type !== 'tool_use') continue;
        const inp = block.input || {};
        const detail = inp.command || inp.file_path || inp.pattern || inp.description || '';
        addProgress(job, `🔧 ${block.name}${detail ? ': ' + detail : ''}`);
      }
    }
    if (ev.type === 'result') {
      reply = typeof ev.result === 'string' ? ev.result : reply;
      isError = !!ev.is_error;
    }
  });
  if ((res.code !== 0 || isError) && !reply) throw new Error(explainFailure('claude', res));
  if (isError) throw new Error(`claude: ${reply}`);
  return { reply, sessionId: sessionId || conv.sessionId };
}

// ---------------------------------------------------------------- projects

async function listProjects() {
  const entries = await fsp.readdir(PROJECTS_DIR, { withFileTypes: true });
  const out = [];
  for (const e of entries) {
    if (!e.isDirectory() || e.name.startsWith('.')) continue;
    const dir = path.join(PROJECTS_DIR, e.name);
    const isGit = fs.existsSync(path.join(dir, '.git'));
    let branch = null; let lastCommit = null; let dirty = false; let remote = null;
    if (isGit) {
      const [b, l, s, r] = await Promise.all([
        run('git', ['-C', dir, 'rev-parse', '--abbrev-ref', 'HEAD']),
        run('git', ['-C', dir, 'log', '-1', '--format=%h %s (%cr)']),
        run('git', ['-C', dir, 'status', '--porcelain']),
        run('git', ['-C', dir, 'remote', 'get-url', 'origin']),
      ]);
      branch = b.stdout.trim() || null;
      lastCommit = l.stdout.trim() || null;
      dirty = s.stdout.trim().length > 0;
      remote = r.code === 0 ? r.stdout.trim().replace(/\/\/[^@/]+@/, '//') : null;
    }
    out.push({ name: e.name, isGit, branch, lastCommit, dirty, remote });
  }
  return out.sort((a, b) => a.name.localeCompare(b.name));
}

async function createProject(body) {
  const name = body.name;
  if (!validProjectName(name)) throw httpError(400, 'Имя проекта: латиница, цифры, . _ - (до 64 символов)');
  const dir = path.join(PROJECTS_DIR, name);
  if (fs.existsSync(dir)) throw httpError(409, 'Проект уже существует');
  if (body.git) {
    if (!/^(https:\/\/|git@)[\w.@:/~-]+$/.test(body.git)) throw httpError(400, 'Некорректный git-адрес');
    const r = await run('git', ['clone', '--', body.git, dir], { timeout: 600_000 });
    if (r.code !== 0) throw httpError(500, `git clone: ${clip(r.stderr, 800)}`);
  } else {
    await fsp.mkdir(dir);
    await run('git', ['-C', dir, 'init', '-q', '-b', 'main']);
    await fsp.writeFile(path.join(dir, 'README.md'), `# ${name}\n`);
    await run('git', ['-C', dir, 'add', '.']);
    await run('git', ['-C', dir, '-c', 'user.name=Jarvis', '-c', 'user.email=jarvis@localhost', 'commit', '-q', '-m', 'Начало проекта']);
  }
  return { name };
}

async function projectDiff(name) {
  if (!validProjectName(name)) throw httpError(400, 'Некорректное имя');
  const dir = path.join(PROJECTS_DIR, name);
  if (!fs.existsSync(path.join(dir, '.git'))) throw httpError(404, 'Не git-проект');
  const [status, logr, show] = await Promise.all([
    run('git', ['-C', dir, 'status', '--short']),
    run('git', ['-C', dir, 'log', '-10', '--format=%h %s (%cr)']),
    run('git', ['-C', dir, 'show', '--stat', '--patch', '--format=%h %s%n%n%b', 'HEAD']),
  ]);
  const uncommitted = await run('git', ['-C', dir, 'diff', 'HEAD']);
  return {
    status: status.stdout,
    log: logr.stdout,
    lastCommit: clip(show.stdout, 40_000),
    uncommitted: clip(uncommitted.stdout, 40_000),
  };
}

async function gitAction(name, action) {
  if (!validProjectName(name)) throw httpError(400, 'Некорректное имя');
  const dir = path.join(PROJECTS_DIR, name);
  const args = { pull: ['pull', '--ff-only'], push: ['push'] }[action];
  if (!args) throw httpError(400, 'Неизвестное действие');
  const r = await run('git', ['-C', dir, ...args], { timeout: 300_000 });
  return { ok: r.code === 0, output: clip((r.stdout + '\n' + r.stderr).trim(), 4000) };
}

// ---------------------------------------------------------------- status

async function cliStatus() {
  const [cx, cxl, cl] = await Promise.all([
    run(CODEX_BIN, ['--version'], { timeout: 15_000 }),
    run(CODEX_BIN, ['login', 'status'], { timeout: 15_000 }),
    run(CLAUDE_BIN, ['--version'], { timeout: 15_000 }),
  ]);
  return {
    server: VERSION,
    codex: { version: cx.stdout.trim() || null, login: (cxl.stdout + cxl.stderr).trim() || null, ok: cxl.code === 0 },
    claude: { version: cl.stdout.trim() || null, tokenConfigured: !!process.env.CLAUDE_CODE_OAUTH_TOKEN || fs.existsSync(path.join(HOME, '.claude', '.credentials.json')) },
    running, queued: queue.length,
  };
}

// ---------------------------------------------------------------- HTTP

function httpError(status, message) {
  const e = new Error(message);
  e.status = status;
  return e;
}

async function readJson(req) {
  let size = 0;
  const chunks = [];
  for await (const chunk of req) {
    size += chunk.length;
    if (size > 256 * 1024) throw httpError(413, 'Слишком большой запрос');
    chunks.push(chunk);
  }
  if (!chunks.length) return {};
  try { return JSON.parse(Buffer.concat(chunks).toString('utf8')); } catch { throw httpError(400, 'Некорректный JSON'); }
}

function send(res, status, body) {
  const data = JSON.stringify(body);
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
  res.end(data);
}

async function handleSend(body) {
  const text = typeof body.text === 'string' ? body.text.trim() : '';
  if (!text) throw httpError(400, 'Пустое сообщение');
  if (text.length > 20_000) throw httpError(400, 'Сообщение слишком длинное');

  let conv = body.conversationId ? conversations.get(body.conversationId) : null;
  if (body.conversationId && !conv) throw httpError(404, 'Диалог не найден');
  if (!conv) {
    const engine = body.engine;
    const mode = body.mode;
    if (!['codex', 'claude'].includes(engine)) throw httpError(400, 'engine: codex или claude');
    if (!['chat', 'code'].includes(mode)) throw httpError(400, 'mode: chat или code');
    if (mode === 'code') {
      if (!validProjectName(body.project) || !fs.existsSync(path.join(PROJECTS_DIR, body.project))) {
        throw httpError(400, 'Выбери существующий проект');
      }
    }
    const now = new Date().toISOString();
    conv = {
      id: newId(), engine, mode, project: mode === 'code' ? body.project : null,
      title: clip(text.split('\n')[0], 60), sessionId: null, createdAt: now, updatedAt: now, messages: [], busy: false,
    };
    conversations.set(conv.id, conv);
  }
  if (conv.busy) throw httpError(409, 'Предыдущий запрос в этом диалоге ещё выполняется');

  conv.busy = true;
  conv.updatedAt = new Date().toISOString();
  conv.messages.push({ role: 'user', text, at: conv.updatedAt, source: body.source || null });
  await saveConversation(conv);

  const job = {
    id: newId(), conversationId: conv.id, text, brief: !!body.brief,
    status: 'queued', reply: null, error: null, progress: [], progressCount: 0, waiters: [], child: null,
    startedAt: null, finishedAt: null,
  };
  jobs.set(job.id, job);
  queue.push(job);
  pump();
  return { conversationId: conv.id, jobId: job.id, conversation: summary(conv) };
}

function waitJob(job, seconds, sinceProgress) {
  if (job.status === 'done' || job.status === 'error') return Promise.resolve();
  if (job.progressCount > sinceProgress) return Promise.resolve();
  return new Promise((resolve) => {
    const timer = setTimeout(done, seconds * 1000);
    function done() { clearTimeout(timer); resolve(); }
    job.waiters.push(done);
  });
}

async function route(req, res) {
  const url = new URL(req.url, 'http://localhost');
  const p = url.pathname.replace(/\/+$/, '') || '/';
  const m = req.method;

  if (p === '/api/health') return send(res, 200, { ok: true, version: VERSION });

  const auth = req.headers.authorization || '';
  if (!auth.startsWith('Bearer ') || !safeEqual(auth.slice(7), TOKEN)) {
    await new Promise((r) => setTimeout(r, 400));
    return send(res, 401, { error: 'Неверный токен' });
  }

  let match;
  if (m === 'GET' && p === '/api/status') return send(res, 200, await cliStatus());
  if (m === 'GET' && p === '/api/projects') return send(res, 200, { projects: await listProjects() });
  if (m === 'POST' && p === '/api/projects') return send(res, 201, await createProject(await readJson(req)));
  if (m === 'GET' && (match = p.match(/^\/api\/projects\/([^/]+)\/diff$/))) return send(res, 200, await projectDiff(decodeURIComponent(match[1])));
  if (m === 'POST' && (match = p.match(/^\/api\/projects\/([^/]+)\/(pull|push)$/))) return send(res, 200, await gitAction(decodeURIComponent(match[1]), match[2]));

  if (m === 'GET' && p === '/api/conversations') {
    const list = [...conversations.values()].sort((a, b) => b.updatedAt.localeCompare(a.updatedAt)).map(summary);
    return send(res, 200, { conversations: list });
  }
  if ((match = p.match(/^\/api\/conversations\/([\w-]+)$/))) {
    const conv = conversations.get(match[1]);
    if (!conv) throw httpError(404, 'Диалог не найден');
    if (m === 'GET') {
      const activeJob = [...jobs.values()].find((j) => j.conversationId === conv.id && (j.status === 'queued' || j.status === 'running'));
      const { busy, sessionId, ...rest } = conv;
      return send(res, 200, { ...rest, busy: !!busy, activeJobId: activeJob ? activeJob.id : null });
    }
    if (m === 'DELETE') {
      if (conv.busy) throw httpError(409, 'Диалог занят');
      conversations.delete(conv.id);
      await fsp.unlink(path.join(CONV_DIR, `${conv.id}.json`)).catch(() => {});
      return send(res, 200, { ok: true });
    }
  }

  if (m === 'POST' && p === '/api/send') return send(res, 202, await handleSend(await readJson(req)));

  if ((match = p.match(/^\/api\/jobs\/([\w-]+)(\/cancel)?$/))) {
    const job = jobs.get(match[1]);
    if (!job) throw httpError(404, 'Задача не найдена (сервер перезапускался?)');
    if (m === 'POST' && match[2]) {
      const qi = queue.indexOf(job);
      if (qi >= 0) {
        queue.splice(qi, 1);
        job.status = 'error'; job.error = 'Отменено';
        const conv = conversations.get(job.conversationId);
        if (conv) { conv.busy = false; await saveConversation(conv); }
        notify(job);
      } else if (job.child) {
        addProgress(job, '⛔ Отменено пользователем');
        job.child.kill('SIGTERM');
      }
      return send(res, 200, publicJob(job));
    }
    if (m === 'GET' && !match[2]) {
      const wait = Math.min(Math.max(Number(url.searchParams.get('wait') || 0), 0), 50);
      const since = Number(url.searchParams.get('since') || 0);
      if (wait) await waitJob(job, wait, since);
      return send(res, 200, publicJob(job));
    }
  }

  throw httpError(404, 'Нет такого адреса');
}

loadConversations();

const server = http.createServer((req, res) => {
  route(req, res).catch((e) => {
    if (!e.status) log('Ошибка', req.method, req.url, e.stack || e);
    if (!res.headersSent) send(res, e.status || 500, { error: e.message || 'Ошибка сервера' });
  });
});
server.requestTimeout = 0;
server.headersTimeout = 30_000;
server.listen(PORT, HOST, () => log(`Jarvis server ${VERSION} на http://${HOST}:${PORT}, проекты: ${PROJECTS_DIR}`));

function shutdown() {
  log('Остановка…');
  for (const j of jobs.values()) if (j.child) j.child.kill('SIGTERM');
  server.close(() => process.exit(0));
  setTimeout(() => process.exit(0), 5000).unref();
}
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
