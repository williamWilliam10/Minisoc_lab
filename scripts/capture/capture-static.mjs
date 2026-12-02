// ==========================================================================
//  MiniSOC-Lab / Solaris - Captures statiques (sans scenario d'attaque)
//  TARGET = mitre | zabbix-hosts | zabbix-latest | grafana
//  OUT    = chemin du PNG a produire
//  ZBX_GROUPS = ids de groupes Zabbix (ex. "22,23") pour la vue Latest data
// ==========================================================================
import { chromium } from 'playwright';

const TARGET = process.env.TARGET;
const OUT = process.env.OUT;
const ZBX_GROUPS = (process.env.ZBX_GROUPS || '22,23').split(',');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const b = await chromium.launch({ args: ['--ignore-certificate-errors'] });
const ctx = await b.newContext({ ignoreHTTPSErrors: true, viewport: { width: 1600, height: 900 } });
const p = await ctx.newPage();

async function wazuhLogin() {
  await p.goto('https://localhost/app/login', { waitUntil: 'domcontentloaded', timeout: 60000 });
  await p.waitForSelector('[data-test-subj="user-name"]', { timeout: 60000 });
  await p.fill('[data-test-subj="user-name"]', 'admin');
  await p.fill('[data-test-subj="password"]', 'SecretPassword');
  await p.click('[data-test-subj="submit"]');
  await p.waitForTimeout(6000);
}
async function zabbixLogin() {
  await p.goto('http://localhost:8080/index.php', { waitUntil: 'domcontentloaded', timeout: 60000 });
  await p.fill('#name', 'Admin');
  await p.fill('#password', 'zabbix');
  await p.click('#enter, button[type="submit"]');
  await p.waitForTimeout(3000);
}
async function grafanaLogin() {
  await p.goto('http://localhost:3000/login', { waitUntil: 'domcontentloaded', timeout: 60000 });
  await p.fill('input[name="user"]', 'admin');
  await p.fill('input[name="password"]', 'admin123');
  await p.click('button[type="submit"]');
  await p.waitForTimeout(4000);
}

if (TARGET === 'mitre') {
  await wazuhLogin();
  await p.goto('https://localhost/app/mitre-attack', { waitUntil: 'domcontentloaded', timeout: 60000 });
  await p.waitForTimeout(12000);
} else if (TARGET === 'zabbix-hosts') {
  await zabbixLogin();
  await p.goto('http://localhost:8080/zabbix.php?action=host.view&filter_rst=1', { waitUntil: 'domcontentloaded', timeout: 60000 });
  await p.waitForTimeout(5000);
} else if (TARGET === 'zabbix-latest') {
  await zabbixLogin();
  await p.goto('http://localhost:8080/zabbix.php?action=latest.view', { waitUntil: 'domcontentloaded', timeout: 60000 });
  await p.waitForTimeout(3000);
  // Le filtre Latest data exige un groupe/hote : on remplit le multiselect Hosts via l'UI.
  // Idempotent : si l'hote est deja un "chip" (filtre memorise), on passe.
  for (const hostName of ['SRV-PARIS-DC01', 'SRV-LYON-FS01']) {
    const already = await p.locator('.multiselect .selected span', { hasText: hostName }).count();
    if (already > 0) continue;
    await p.click('#hostids_0_ms');
    await p.type('#hostids_0_ms', hostName, { delay: 40 });
    const sugg = p.locator('.multiselect-suggest li, .available li', { hasText: hostName }).first();
    try {
      await sugg.waitFor({ state: 'visible', timeout: 8000 });
      await sugg.click();
    } catch {
      // deja selectionne : on ferme la liste de suggestions
      await p.keyboard.press('Escape');
    }
    await p.waitForTimeout(600);
  }
  // appliquer le filtre
  await p.click('button[name="filter_apply"], button:has-text("Apply")');
  await p.waitForTimeout(5000);
} else if (TARGET === 'grafana') {
  await grafanaLogin();
  await p.goto('http://localhost:3000/d/solaris-supervision/?from=now-3h&to=now&kiosk', { waitUntil: 'domcontentloaded', timeout: 60000 });
  await p.waitForTimeout(10000);
} else {
  console.error('TARGET inconnu:', TARGET);
  process.exit(1);
}

await p.screenshot({ path: OUT });
console.log('[' + TARGET + '] capture -> ' + OUT);
await b.close();
