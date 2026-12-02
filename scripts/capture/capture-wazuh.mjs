// ==========================================================================
//  MiniSOC-Lab / Solaris - Capture Wazuh (ecran + video) d'un scenario C.5
//  Pilote par variables d'environnement :
//    WZ_QUERY    : filtre KQL (ex. "rule.groups:solaris_ransomware")
//    WZ_OUT      : chemin du PNG a produire
//    WZ_VIDEO    : chemin du .webm a produire (optionnel)
//    WZ_TRIGGER  : commande shell declenchant le scenario (optionnel)
//    WZ_TITLE    : libelle affiche dans les logs
//  Enregistre une video pendant que le scenario est declenche, et prend une
//  capture quand de nouvelles alertes apparaissent.
// ==========================================================================
import { chromium } from 'playwright';
import { spawn } from 'node:child_process';
import { rename } from 'node:fs/promises';

const URL_BASE = 'https://localhost';
const USER = process.env.WZ_USER || 'admin';
const PASS = process.env.WZ_PASS || 'SecretPassword';
const QUERY = process.env.WZ_QUERY || '';
const OUT = process.env.WZ_OUT;
const VIDEO = process.env.WZ_VIDEO || '';
const TRIGGER = process.env.WZ_TRIGGER || '';
const TITLE = process.env.WZ_TITLE || QUERY;

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function discoverUrl(query) {
  const cols = 'columns:!(agent.name,rule.description,rule.level,rule.id)';
  return URL_BASE + '/app/data-explorer/discover#?'
    + '_g=(time:(from:now-30m,to:now))'
    + "&_q=(filters:!(),query:(language:kuery,query:'" + query.replace(/ /g, '%20') + "'))"
    + '&_a=(discover:(' + cols + ',sort:!()),metadata:(indexPattern:\'wazuh-alerts-*\',view:discover))';
}

async function hitCount(p) {
  const el = await p.$('[data-test-subj="discoverQueryHits"]');
  if (!el) return -1;
  const t = (await el.innerText()).replace(/[^0-9]/g, '');
  return t ? parseInt(t, 10) : 0;
}

async function login(p) {
  await p.goto(URL_BASE + '/app/login', { waitUntil: 'domcontentloaded', timeout: 60000 });
  await p.waitForSelector('[data-test-subj="user-name"]', { timeout: 60000 });
  await p.fill('[data-test-subj="user-name"]', USER);
  await p.fill('[data-test-subj="password"]', PASS);
  await p.click('[data-test-subj="submit"]');
  await p.waitForTimeout(6000);
}

async function refresh(p) {
  const btn = await p.$('[data-test-subj="querySubmitButton"]');
  if (btn) { await btn.click(); } else { await p.reload({ waitUntil: 'domcontentloaded' }); }
}

function runTrigger(cmd) {
  return new Promise((resolve) => {
    const c = spawn('bash', ['-c', cmd], { stdio: 'inherit' });
    c.on('close', (code) => resolve(code));
  });
}

const b = await chromium.launch({ args: ['--ignore-certificate-errors'] });
const ctxOpts = { ignoreHTTPSErrors: true, viewport: { width: 1600, height: 900 } };
if (VIDEO) ctxOpts.recordVideo = { dir: process.env.WZ_VIDEO_DIR || '.', size: { width: 1600, height: 900 } };
const ctx = await b.newContext(ctxOpts);
const p = await ctx.newPage();

console.log('[' + TITLE + '] connexion a Wazuh');
await login(p);
await p.goto(discoverUrl(QUERY), { waitUntil: 'domcontentloaded', timeout: 60000 });
await p.waitForTimeout(8000);
const baseline = await hitCount(p);
console.log('[' + TITLE + '] alertes avant declenchement : ' + baseline);

let trig = Promise.resolve(0);
if (TRIGGER) {
  console.log('[' + TITLE + '] declenchement du scenario...');
  trig = runTrigger(TRIGGER);
}

// Rafraichit jusqu'a ce que de nouvelles alertes apparaissent (ou 180 s)
let found = false;
for (let i = 0; i < 36; i++) {
  await sleep(5000);
  await refresh(p);
  await p.waitForTimeout(2500);
  const n = await hitCount(p);
  if (n > baseline) { console.log('[' + TITLE + '] nouvelles alertes : ' + n); found = true; break; }
}
await trig;
if (!found) { await refresh(p); await p.waitForTimeout(4000); console.log('[' + TITLE + '] (pas d\'augmentation detectee, capture de l\'etat courant)'); }

// Stabilisation optionnelle : laisse le temps aux alertes tardives (ex. succes SSH
// apres les echecs) d'etre indexees, puis rafraichit avant la capture finale.
const settle = parseInt(process.env.WZ_SETTLE || '0', 10);
if (settle > 0) {
  console.log('[' + TITLE + '] stabilisation ' + settle + 's pour les alertes tardives...');
  await sleep(settle * 1000);
  await refresh(p);
  await p.waitForTimeout(3000);
  const nf = await hitCount(p);
  console.log('[' + TITLE + '] alertes apres stabilisation : ' + nf);
}

await p.waitForTimeout(2500);
if (OUT) { await p.screenshot({ path: OUT }); console.log('[' + TITLE + '] capture -> ' + OUT); }

const video = VIDEO ? p.video() : null;
await ctx.close();
if (video && VIDEO) { const tmp = await video.path(); await rename(tmp, VIDEO); console.log('[' + TITLE + '] video -> ' + VIDEO); }
await b.close();
