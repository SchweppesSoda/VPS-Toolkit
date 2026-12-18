import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const scriptPath = resolve(repoRoot, 'scripts/po0/nftables/clients/egern/po0-firewall.js');
const compatibilityScriptPath = resolve(repoRoot, 'scripts/po0/relay/egern/po0-ssh-ip-report.js');
const yamlPath = resolve(repoRoot, 'scripts/po0/nftables/clients/egern/PO0-Firewall.yaml');
const source = await readFile(scriptPath, 'utf8');
const compatibilitySource = await readFile(compatibilityScriptPath, 'utf8');
const yamlSource = await readFile(yamlPath, 'utf8');
const compatibilityYaml = await readFile(resolve(repoRoot, 'scripts/po0/relay/egern/PO0-SSH-IP-Report.yaml'), 'utf8');
const previousScript = await readFile(resolve(repoRoot, 'scripts/po0/nftables/clients/egern/po0-ssh-ip-report.js'), 'utf8');
const previousYaml = await readFile(resolve(repoRoot, 'scripts/po0/nftables/clients/egern/PO0-SSH-IP-Report.yaml'), 'utf8');
const moduleUrl = `data:text/javascript;base64,${Buffer.from(source).toString('base64')}`;
const { default: runEgernReport } = await import(moduleUrl);

const CONFIG_STORAGE_KEY = 'po0-ssh-ip-report:config:v1';
const STATE_STORAGE_KEY = 'po0-ssh-ip-report:last';
const OFFICIAL_STORAGE_KEY = 'po0-ssh-ip-report:official:v1';
const REPORT_LOCK_KEY = 'po0-ssh-ip-report:run-lock:v1';
const API_BASE = 'https://43.142.1.200/api/firewall';

function createStorage(initial = {}) {
  const values = new Map(Object.entries(initial));
  return {
    values,
    async get(key) { return values.get(key) ?? null; },
    async set(key, value) { values.set(key, value); },
    async delete(key) { values.delete(key); },
  };
}

function response(payload, status = 200) {
  return {
    status,
    async json() { return payload; },
    async text() { return JSON.stringify(payload); },
  };
}

function envWith(overrides = {}) {
  return {
    PO0_FIREWALL_TOKENS: 'pgnfw_egern_alpha_not_real',
    ...overrides,
  };
}

function createContext({
  env = {},
  trigger = 'generic manual now',
  storage = createStorage(),
  ssid = '',
  widgetFamily = '',
  request = null,
  httpGet,
  httpPost,
  sshConnect,
} = {}) {
  const calls = {
    get: [],
    post: [],
    ssh: 0,
    order: [],
    notifications: [],
    logs: [],
  };
  const ctx = {
    name: trigger,
    trigger,
    widgetFamily,
    env: envWith(env),
    request,
    device: {
      wifi: ssid ? { ssid } : {},
      ipv4: { address: '192.168.1.20', gateway: '192.168.1.1' },
    },
    storage,
    http: {
      async get(url, options) {
        calls.get.push({ url, options });
        calls.order.push(`GET ${url}`);
        if (httpGet) return await httpGet(url, options, calls);
        return response({ enabled: true, currentIp: '203.0.113.10/24', limit: 5, whitelist: [] });
      },
      async post(url, options) {
        calls.post.push({ url, options });
        calls.order.push(`POST ${url}`);
        if (httpPost) return await httpPost(url, options, calls);
        return response({
          enabled: true,
          currentIp: '203.0.113.10/24',
          limit: 5,
          whitelist: [{ ip: '203.0.113.10/24', slot: 0 }],
        });
      },
    },
    ssh: {
      async connect(config) {
        calls.ssh += 1;
        calls.order.push('SSH');
        calls.sshConfig = config;
        if (sshConnect) return await sshConnect(config, calls);
        return {
          async exec() { return { code: 0, stdout: 'SSH OK' }; },
          async close() {},
        };
      },
    },
    notify(message) { calls.notifications.push(message); },
    log(message) { calls.logs.push(message); },
  };
  return { ctx, calls, storage };
}

function officialPayload({ currentIp = '203.0.113.10/24', whitelist = [], limit = 5, enabled = true } = {}) {
  return { enabled, currentIp, limit, whitelist };
}

async function stateOf(storage) {
  const raw = await storage.get(STATE_STORAGE_KEY);
  return raw ? JSON.parse(raw) : null;
}

async function officialStateOf(storage) {
  const raw = await storage.get(OFFICIAL_STORAGE_KEY);
  return raw ? JSON.parse(raw) : null;
}

function visibleText(value) {
  return JSON.stringify(value);
}

function deferred() {
  let resolve;
  const promise = new Promise((nextResolve) => {
    resolve = nextResolve;
  });
  return { promise, resolve };
}

async function testHitUsesDirectGetOnlyAndStaysQuiet() {
  const token = 'pgnfw_egern_hit_not_real';
  const { ctx, calls, storage } = createContext({
    trigger: 'schedule',
    env: { PO0_FIREWALL_TOKENS: `${token}@0` },
    httpGet(url, options) {
      assert.equal(options.policy, 'DIRECT');
      assert.equal(options.credentials, 'omit');
      assert.equal(options.redirect, 'error');
      assert.equal(options.insecureTls, false);
      assert.equal(url, `${API_BASE}/${token}`);
      return response(officialPayload({ whitelist: [{ ip: '203.0.113.10/24', slot: 0 }] }));
    },
    httpPost() { throw new Error('hit must not POST'); },
  });

  const result = await runEgernReport(ctx);
  const official = await officialStateOf(storage);
  assert.equal(result.ok, true);
  assert.equal(result.ip, '203.0.113.10');
  assert.equal(result.official.currentIp, '203.0.113.10/24');
  assert.equal(calls.get.length, 1);
  assert.equal(calls.post.length, 0);
  assert.equal(calls.ssh, 0);
  assert.equal(calls.notifications.length, 0);
  assert.equal(official.status, 'success');
  assert.equal(official.entries[0].status, 'hit');
  assert.equal(official.entries[0].currentInWhitelist, true);
  assert.equal(official.entries[0].used, 1);
  assert.equal(official.entries[0].limit, 5);
  assert.equal(visibleText(result).includes(token), false);
  assert.equal(visibleText(official).includes(token), false);
}

async function testOfficialOnlyIgnoresSshSchemaDefaults() {
  const token = 'pgnfw_egern_defaults_not_real';
  const { ctx, calls } = createContext({
    env: {
      PO0_FIREWALL_TOKENS: token,
      PO0_PORT: '22',
      PO0_USER: 'root',
      PO0_SCRIPT: '/root/nftables-relay-manager.sh',
      SSH_REPORT_SOURCE: 'egern',
      REPORT_IDENTITY: 'egern',
      TTL_SECONDS: '43200',
      AUTO_REPORT_INTERVAL_SECONDS: '3600',
    },
    httpGet() { return response(officialPayload()); },
    sshConnect() { throw new Error('schema defaults must not enable SSH'); },
  });
  const result = await runEgernReport(ctx);
  assert.equal(result.ok, true);
  assert.equal(calls.get.length, 1);
  assert.equal(calls.ssh, 0);
}

async function testMissingReportsWithFixedSlotAndNotifiesUpdate() {
  const token = 'pgnfw_egern_missing_not_real';
  const { ctx, calls, storage } = createContext({
    env: { PO0_FIREWALL_TOKENS: `${token}@3` },
    httpGet(url) {
      assert.equal(url, `${API_BASE}/${token}`);
      return response(officialPayload({ whitelist: [{ ip: '198.51.100.1/24', slot: 1 }] }));
    },
    httpPost(url, options) {
      assert.equal(url, `${API_BASE}/${token}/add?slot=3`);
      assert.equal(options.policy, 'DIRECT');
      return response(officialPayload({
        currentIp: '203.0.113.10/24',
        whitelist: [{ ip: '203.0.113.10/24', slot: 3 }],
      }));
    },
  });

  const result = await runEgernReport(ctx);
  assert.equal(result.ok, true);
  assert.equal(calls.get.length, 1);
  assert.equal(calls.post.length, 1);
  assert.equal(calls.notifications.length, 1);
  assert.match(calls.notifications[0].body, /账号 1/);
  assert.match(calls.notifications[0].body, /槽位 #4/);
  const official = await officialStateOf(storage);
  assert.equal(official.entries[0].status, 'updated');
  assert.equal(official.entries[0].fixedSlot, 3);
  assert.equal(official.entries[0].currentIp, '203.0.113.10/24');
  assert.equal(visibleText(result).includes(token), false);
  assert.equal(visibleText(calls.notifications).includes(token), false);
}

async function testSharedNetworkDoesNotClaimAnotherSlot() {
  const token = 'pgnfw_shared_network_not_real';
  for (const trigger of ['PO0 官方防火墙状态（只读）', '仅官方防火墙强制上报', 'PO0 防火墙上报状态', 'schedule', 'network']) {
    for (const existingSlot of [1, null]) {
      const run = createContext({
        trigger, env: { PO0_FIREWALL_TOKENS: token + '@0|新设备|600' },
        httpGet() { return response(officialPayload({ whitelist: [{ ip: '203.0.113.0/24', slot: existingSlot }] })); },
        httpPost() { return response({ error: 'slot conflict' }, 403); },
      });
      const result = await runEgernReport(run.ctx);
      const official = await officialStateOf(run.storage);
      assert.equal(run.calls.get.length, 1);
      assert.equal(run.calls.post.length, 0, trigger + ' must reuse the already authorized network');
      assert.equal(official.ok, true);
      assert.equal(official.successCount, 1);
      assert.equal(official.entries[0].status, 'shared');
      assert.equal(official.entries[0].currentInWhitelist, true);
      assert.equal(official.entries[0].fixedSlot, 0, 'retain configured slot for the next network');
      assert.equal(official.entries[0].coveredSlot, existingSlot);
      if (result?.type === 'widget') assert.match(visibleText(result), /共用/);
      assert.equal(visibleText({ official, result, logs: run.calls.logs, notifications: run.calls.notifications }).includes(token), false);
      assert.equal(run.calls.notifications.length, 0, 'sharing an existing network is not a new write');
      const saved = JSON.parse(await run.storage.get(CONFIG_STORAGE_KEY));
      assert.match(saved.values.PO0_FIREWALL_TOKENS, /@0/);
      const switched = createContext({
        trigger: 'network', storage: run.storage,
        httpGet() { return response(officialPayload({ currentIp: '198.51.100.27/24', whitelist: [{ ip: '203.0.113.0/24', slot: existingSlot }] })); },
        httpPost(url) {
          assert.equal(url, API_BASE + '/' + token + '/add?slot=0');
          return response(officialPayload({ currentIp: '198.51.100.27/24', whitelist: [{ ip: '198.51.100.0/24', slot: 0 }] }));
        },
      });
      await runEgernReport(switched.ctx);
      assert.equal(switched.calls.post.length, 1);
      assert.equal((await officialStateOf(run.storage)).entries[0].status, 'updated');
    }
  }
  const sameSlot = createContext({
    env: { PO0_FIREWALL_TOKENS: token + '@0' },
    httpGet() { return response(officialPayload({ whitelist: [{ ip: '203.0.113.0/24', slot: 0 }] })); },
  });
  await runEgernReport(sameSlot.ctx);
  assert.equal(sameSlot.calls.post.length, 0, 'compare /24 networks, not the last IPv4 octet');
  assert.equal((await officialStateOf(sameSlot.storage)).entries[0].status, 'hit');
}

async function testPost403RechecksOnceWithoutRepeatingWrite() {
  const token = 'pgnfw_post_403_not_real';
  for (const confirmed of [true, false]) {
    for (const thrown of [true, false]) {
      const run = createContext({
        env: { PO0_FIREWALL_TOKENS: token + '@0' },
        httpGet(url, options, calls) {
          assert.equal(options.policy, 'DIRECT');
          return response(officialPayload({ whitelist: confirmed && calls.get.length > 1 ? [{ ip: '203.0.113.0/24', slot: 1 }] : [] }));
        },
        httpPost(url, options) {
          assert.equal(options.policy, 'DIRECT');
          if (thrown) throw new Error('status: 403, body: secret ' + token + ' Bearer private-value');
          return response({ error: token + ' Bearer private-value' }, 403);
        },
      });
      const result = await runEgernReport(run.ctx);
      const state = await officialStateOf(run.storage);
      assert.deepEqual(run.calls.order, ['GET ' + API_BASE + '/' + token, 'POST ' + API_BASE + '/' + token + '/add?slot=0', 'GET ' + API_BASE + '/' + token]);
      assert.equal(state.ok, confirmed);
      assert.equal(state.entries[0].status, confirmed ? 'shared' : 'error');
      if (!confirmed) assert.match(state.entries[0].error, /更新失败（HTTP 403）/);
      const visible = visibleText({ state, result, logs: run.calls.logs, notifications: run.calls.notifications });
      assert(!visible.includes(token));
      assert(!visible.includes('private-value'));
    }
  }
  const failedRecheck = createContext({
    httpGet(url, options, calls) {
      if (calls.get.length > 1) throw new Error('verification unavailable');
      return response(officialPayload());
    },
    httpPost() { return response({}, 403); },
  });
  await runEgernReport(failedRecheck.ctx);
  assert.equal(failedRecheck.calls.post.length, 1);
  assert.match((await officialStateOf(failedRecheck.storage)).entries[0].error, /更新失败（HTTP 403）/);
}

async function testGet403DoesNotPostOrAssumeSlotConflict() {
  const token = 'pgnfw_get_403_not_real';
  const run = createContext({
    env: { PO0_FIREWALL_TOKENS: token },
    httpGet() { return response({ error: token }, 403); },
  });
  await runEgernReport(run.ctx);
  const state = await officialStateOf(run.storage);
  assert.equal(run.calls.get.length, 1);
  assert.equal(run.calls.post.length, 0);
  assert.match(state.entries[0].error, /查询失败（HTTP 403）/);
  assert.doesNotMatch(state.entries[0].error, /槽位冲突|pgnfw_/);
}

async function testWidgetAndReportStatusInitializeSavedToken() {
  const token = 'pgnfw_egern_widget_initialize_not_real';
  const now = 1000000000;
  globalThis.__PO0_EGERN_TEST_NOW = now;
  for (const scenario of [
    { trigger: 'PO0 防火墙上报状态', widgetFamily: 'systemMedium', ssid: 'CafeWiFi' },
    { trigger: 'PO0 防火墙上报状态', widgetFamily: 'systemMedium', ssid: 'HomeWiFi' },
    { trigger: 'PO0 防火墙上报状态', ssid: 'HomeWiFi' },
    { trigger: 'PO0 SSH 上报状态', widgetFamily: 'systemMedium', ssid: 'CafeWiFi' },
    { trigger: 'PO0 SSH 上报状态', widgetFamily: 'systemMedium', ssid: 'HomeWiFi' },
    { trigger: 'PO0 SSH 上报状态', ssid: 'CafeWiFi' },
    { trigger: 'schedule', widgetFamily: 'systemMedium', ssid: 'HomeWiFi' },
  ]) {
    const storage = createStorage({
      [CONFIG_STORAGE_KEY]: JSON.stringify({ version: 1, values: {
        PO0_FIREWALL_TOKENS: token + '@2', SKIP_WIFI_SSIDS: 'HomeWiFi',
      } }),
      [OFFICIAL_STORAGE_KEY]: JSON.stringify({
        version: 1, ok: true, status: 'success', entries: [],
        lastAttemptAt: new Date(now - 1000).toISOString(),
      }),
    });
    const readOnly = createContext({
      trigger: 'PO0 官方防火墙状态（只读）', storage, ssid: scenario.ssid,
    });
    const before = await runEgernReport(readOnly.ctx);
    assert.equal(readOnly.calls.get.length, 1);
    assert.equal(readOnly.calls.post.length, 0);
    assert.match(visibleText(before), /当前网段未放行（只读）/);

    let whitelist = [];
    const refresh = createContext({
      ...scenario, storage,
      env: { PO0_FIREWALL_TOKENS: 'pgnfw_synced_other_device_not_real@4' },
      httpGet(url, options) {
        assert.equal(url, API_BASE + '/' + token);
        assert.equal(options.policy, 'DIRECT');
        return response(officialPayload({ whitelist }));
      },
      httpPost(url, options) {
        assert.equal(url, API_BASE + '/' + token + '/add?slot=2');
        assert.equal(options.policy, 'DIRECT');
        whitelist = [{ ip: '203.0.113.10/24', slot: 2 }];
        return response(officialPayload({ whitelist }));
      },
    });
    const widget = await runEgernReport(refresh.ctx);
    assert.equal(widget.type, 'widget');
    assert.deepEqual(refresh.calls.order, ['GET ' + API_BASE + '/' + token, 'POST ' + API_BASE + '/' + token + '/add?slot=2']);
    const official = await officialStateOf(storage);
    assert.equal(official.status, 'success');
    assert.equal(official.entries[0].status, 'updated');
    assert.equal(official.lastAttemptAt, new Date(now).toISOString());
    assert.equal(official.lastSuccessAt, new Date(now).toISOString());
    assert.match(visibleText(widget), /已放行/);
    assert.doesNotMatch(visibleText(widget), /当前网段未放行/);

    await runEgernReport(refresh.ctx);
    assert.equal(refresh.calls.get.length, 2, 'each refresh must check even within the automatic interval');
    assert.equal(refresh.calls.post.length, 1, 'a matching slot must not be written again');
    assert.equal((await officialStateOf(storage)).entries[0].status, 'hit');
    assert.equal(visibleText({ widget, official, logs: refresh.calls.logs, notifications: refresh.calls.notifications }).includes(token), false);
  }
}

async function testValidMissingStatusReturnsSuccessWithoutPost() {
  const token = 'pgnfw_egern_status_not_real';
  const { ctx, calls, storage } = createContext({
    trigger: 'PO0 官方防火墙状态（只读）',
    env: { PO0_FIREWALL_TOKENS: token },
    httpGet() {
      return response(officialPayload({ whitelist: [{ ip: '198.51.100.1/24', slot: null }] }));
    },
    httpPost() { throw new Error('status must not POST'); },
  });
  const result = await runEgernReport(ctx);
  const official = await officialStateOf(storage);
  assert.equal(official.ok, true);
  assert.equal(official.status, 'status');
  assert.equal(official.entries[0].status, 'missing');
  assert.equal(result.type, 'widget');
  assert.equal(calls.post.length, 0);
}

async function testGetFailureNeverPostsAndDoesNotLeakToken() {
  const token = 'pgnfw_egern_get_failure_not_real';
  const { ctx, calls, storage } = createContext({
    env: { PO0_FIREWALL_TOKENS: token },
    httpGet() { throw new Error(`transport included ${token}`); },
    httpPost() { throw new Error('GET failure must not POST'); },
  });
  const result = await runEgernReport(ctx);
  assert.equal(result.ok, false);
  assert.equal(calls.get.length, 2);
  assert.equal(calls.post.length, 0);
  assert.equal((await officialStateOf(storage)).entries[0].status, 'error');
  assert.equal(visibleText(result).includes(token), false);
  assert.equal(visibleText(calls.notifications).includes(token), false);
  assert.equal(visibleText(calls.logs).includes(token), false);
}

async function testAccountAndServiceLists() {
  const storage = createStorage();
  const tokens = ['a', 'b', 'c', 'd'].map(suffix => 'pgnfw_' + 'list_test_' + suffix);
  const [a, b, c, d] = tokens;
  const save = async env => {
    const run = createContext({ storage, trigger: 'PO0 防火墙 · 保存配置', env });
    const text = visibleText(await runEgernReport(run.ctx));
    assert.deepEqual(run.calls.order, []);
    assert.doesNotMatch(text + visibleText(run.calls.notifications) + visibleText(run.calls.logs), /pgnfw_|91001|91002/);
    return text;
  };
  for (const sep of [' ', '\t', '\r', '\n', '\r\n', ',', ';', '  ;,\t;,\n ']) {
    const input = {
      PO0_FIREWALL_TOKENS: [a + '@0|手机  1', b, c + '|工作 手机'].join(sep),
      PO0_FIREWALL_WIFI_TOKENS: [d + '|客厅 Wi-Fi', a + '@3'].join(sep),
      PO0_FIREWALL_SERVICE_IDS: sep + ['91001', '91002', '91003', '91004'].join(sep) + sep,
      OFFICIAL_API_CHANNEL: 'Cloudflare',
    };
    assert.match(await save(input), /配置已保存/);
    const { values } = JSON.parse(await storage.get(CONFIG_STORAGE_KEY));
    assert.equal(values.PO0_FIREWALL_TOKENS, [a + '@0', b, c].join('\n'));
    assert.equal(values.PO0_FIREWALL_NAMES, '手机  1;;工作 手机');
    assert.equal(values.PO0_FIREWALL_WIFI_TOKENS, d + '\n' + a + '@3');
    assert.equal(values.PO0_FIREWALL_WIFI_NAMES, '客厅 Wi-Fi;');
    assert.equal(values.PO0_FIREWALL_SERVICE_IDS, '91001;91002;91003;91004');
  }
  const wifi = createContext({ storage, trigger: 'PO0 防火墙 · 查询白名单', ssid: 'Test',
    env: { OFFICIAL_NETWORK_TARGETS_ENABLED: 'true', OFFICIAL_API_CHANNEL: 'Cloudflare' } });
  await runEgernReport(wifi.ctx);
  assert.deepEqual(wifi.calls.get.map(({ url }) => url.split('serviceId=')[1]), ['91004&token=' + d, '91001&token=' + a]);
  assert.equal(wifi.calls.post.length, 0);
  const before = await storage.get(CONFIG_STORAGE_KEY);
  const reordered = { PO0_FIREWALL_TOKENS: [b, a, c].join(' ') };
  assert.match(await save({ ...reordered, PO0_FIREWALL_SERVICE_IDS: '91001 91002,91003\n91004' }), /账号顺序已变更/);
  for (const [ids, error] of [
    ['91001 91002 91003', /数量/], ['，；', /中文分隔符/], ['91001 91002 x 91004', /正整数/],
    ['91001 91002 0 91004', /正整数/], ['91001 91002 1234567890123 91004', /正整数/],
  ]) {
    assert.match(await save({ PO0_FIREWALL_TOKENS: tokens.slice(0, 3).join(' '), PO0_FIREWALL_SERVICE_IDS: ids }), error);
  }
  assert.match(await save({ PO0_FIREWALL_TOKENS: a + '|手机 ' + a + '@3' }), /重复/);
  assert.match(await save({ PO0_FIREWALL_TOKENS: ';,' }), /配置无效/);
  for (const sep of ['，', '；', '\u3000']) {
    for (const field of ['PO0_FIREWALL_TOKENS', 'PO0_FIREWALL_WIFI_TOKENS', 'PO0_FIREWALL_SERVICE_IDS']) {
      const value = field.endsWith('IDS') ? ['91001','91002','91003','91004'].join(sep) : a + '|工作 手机' + sep + b;
      assert.match(await save({ [field]: value }), /中文分隔符/);
      assert.equal(await storage.get(CONFIG_STORAGE_KEY), before);
    }
  }
  const legacy = JSON.parse(before);
  legacy.values.PO0_FIREWALL_TOKENS = [a + '@0', b, c].join('，');
  legacy.values.PO0_FIREWALL_WIFI_TOKENS = d + '；' + a + '@3';
  legacy.values.PO0_FIREWALL_SERVICE_IDS = '91001，91002；91003，91004';
  // A list saved by the preceding client already has the retirement marker.
  const oldStore = createStorage({ [CONFIG_STORAGE_KEY]: JSON.stringify(legacy), [CONFIG_STORAGE_KEY + ':official-only-v1']: '1' });
  const oldRead = createContext({ storage: oldStore, trigger: 'PO0 防火墙 · 查询白名单', ssid: 'Test',
    env: { OFFICIAL_NETWORK_TARGETS_ENABLED: 'true', OFFICIAL_API_CHANNEL: 'Cloudflare' } });
  await runEgernReport(oldRead.ctx);
  assert.deepEqual(oldRead.calls.get.map(({url}) => url), wifi.calls.get.map(({url}) => url));
  assert.equal(await oldStore.get(CONFIG_STORAGE_KEY), JSON.stringify(legacy));
  const firstLaunch = createStorage({ [CONFIG_STORAGE_KEY]: JSON.stringify(legacy) });
  const unmarked = createContext({ storage: firstLaunch, trigger: 'PO0 防火墙 · 查询白名单', ssid: 'Test',
    env: { OFFICIAL_NETWORK_TARGETS_ENABLED: 'true', OFFICIAL_API_CHANNEL: 'Cloudflare' } });
  await runEgernReport(unmarked.ctx);
  assert.deepEqual(unmarked.calls.get.map(({url}) => url), wifi.calls.get.map(({url}) => url));
  assert.equal(await firstLaunch.get(CONFIG_STORAGE_KEY), JSON.stringify(legacy));
  assert.equal(await firstLaunch.get(CONFIG_STORAGE_KEY + ':pre-retirement-v1'), null);
  assert.equal(await firstLaunch.get(CONFIG_STORAGE_KEY + ':official-only-v1'), null);
  assert.equal(await storage.get(CONFIG_STORAGE_KEY), before);
  assert.match(await save(reordered), /配置已保存/);
  assert.equal(JSON.parse(await storage.get(CONFIG_STORAGE_KEY)).values.PO0_FIREWALL_SERVICE_IDS, '91002;91001;91003;91004');
}

async function testTransportAndLimits() {
  const token = 'pgnfw_egern_routes';
  const target = (channel, serviceIds = '', slot = '') => ({
    PO0_FIREWALL_TOKENS: token + slot, OFFICIAL_API_CHANNEL: channel, PO0_FIREWALL_SERVICE_IDS: serviceIds,
  });
  const send = async (input, storage, httpGet, httpPost) => {
    const env = typeof input === 'string' ? { PO0_FIREWALL_TOKENS: input } : input;
    const run = createContext({ env, storage, httpGet, httpPost });
    const result = await runEgernReport(run.ctx);
    return { ...run, result };
  };
  const picker = yamlSource.match(/OFFICIAL_API_CHANNEL:\s+name: 上报通道\s+options: (\[.+\])/);
  assert.deepEqual(JSON.parse(picker[1]), ['自动', '43.142.1.200', '124.221.69.228', 'Cloudflare']);
  assert.doesNotMatch(yamlSource, /Token:(?:old|new|服务编号)/);
  const local = createStorage();
  const missing = createContext({storage:local, trigger:'PO0 防火墙 · 保存配置', env:target('Cloudflare')});
  assert.match(visibleText(await runEgernReport(missing.ctx)), /请填写服务编号/);
  assert.deepEqual(missing.calls.order, []);
  assert.equal(await local.get(CONFIG_STORAGE_KEY), null);
  const saved = createContext({ storage: local, trigger: 'PO0 防火墙 · 保存配置',
    env: { ...target('自动', '123;456', '@0|手机'), PO0_FIREWALL_WIFI_TOKENS: 'pgnfw_wifi@2|家里;' + token + '@3' } });
  await runEgernReport(saved.ctx);
  assert.deepEqual(saved.calls.order, []);
  const before = await local.get(CONFIG_STORAGE_KEY);
  assert.equal(JSON.parse(before).values.PO0_FIREWALL_TOKENS, token + '@0');
  const settings = createContext({ storage: local, trigger: 'PO0 防火墙 · 查看配置',
    env: { OFFICIAL_API_CHANNEL: '124.221.69.228' } });
  assert.match(visibleText(await runEgernReport(settings.ctx)), /上报通道：124\.221\.69\.228/);
  assert.deepEqual(settings.calls.order, []);
  const live = await send({OFFICIAL_API_CHANNEL:'124.221.69.228'}, local);
  assert.equal(live.calls.get[0].url, 'https://124.221.69.228/api/firewall/' + token);
  assert.equal(live.calls.post[0].url, live.calls.get[0].url + '/add?slot=0');
  const wifi = createContext({storage:local, trigger:'查询官方白名单', ssid:'Test',
    env:{OFFICIAL_NETWORK_TARGETS_ENABLED:'true', OFFICIAL_API_CHANNEL:'Cloudflare'}});
  await runEgernReport(wifi.ctx);
  assert.deepEqual(wifi.calls.get.map(({url}) => url.split('serviceId=')[1]), ['456&token=pgnfw_wifi', '123&token=' + token]);
  assert.equal(wifi.calls.post.length, 0);
  assert.equal(await local.get(CONFIG_STORAGE_KEY), before);
  const invalid = createContext({storage:local, trigger:'PO0 防火墙 · 保存配置', env:{PO0_FIREWALL_SERVICE_IDS:'99'}});
  await runEgernReport(invalid.ctx);
  assert.equal(await local.get(CONFIG_STORAGE_KEY), before);
  const reordered = { PO0_FIREWALL_TOKENS: 'pgnfw_wifi@0;' + token + '@1', PO0_FIREWALL_WIFI_TOKENS: '-' };
  const edit = async env => {
    await runEgernReport(createContext({ storage:local, trigger:'PO0 防火墙 · 保存配置', env }).ctx);
    return JSON.parse(await local.get(CONFIG_STORAGE_KEY)).values.PO0_FIREWALL_SERVICE_IDS;
  };
  assert.equal(await edit({ ...reordered, PO0_FIREWALL_SERVICE_IDS:'123;456' }), '123;456');
  assert.equal(await local.get(CONFIG_STORAGE_KEY), before);
  assert.equal(await edit(reordered), '456;123');
  assert.equal(await edit({ PO0_FIREWALL_SERVICE_IDS:'-' }), undefined);
  assert.equal((await send(token + ':old', createStorage())).calls.order.length, 0);
  assert.equal((await send(target('invalid'), createStorage())).calls.order.length, 0);
  const backup = await send(token, createStorage(), (url, options, calls) =>
    calls.get.length === 1 ? response({}, 502) : response(officialPayload()));
  const legacy = 'https://124.221.69.228/api/firewall/' + token;
  assert.deepEqual(backup.calls.order, ['GET ' + API_BASE + '/' + token, 'GET ' + legacy, 'POST ' + legacy + '/add']);
  const cf = await send(target('Cloudflare', '123'), createStorage(), (url, options, calls) =>
    response(officialPayload({whitelist: calls.get.length === 3 ? [{ip:'203.0.113.0/24'}] : []})));
  assert.equal(cf.calls.get[1].url, 'https://console.po0.io/modules/servers/penguin/api/firewall.php?action=add&serviceId=123&token=' + token);
  assert.equal(cf.calls.get.length, 3);
  assert.equal(cf.calls.post.length, 0);
  assert(cf.result.ok);
  const cfStatus = cf.calls.get[1].url.replace('action=add', 'action=status');
  assert.equal(cf.calls.get[0].url, cfStatus);
  assert.equal(cf.calls.get[2].url, cfStatus);
  const fixed = await send(target('Cloudflare', '123', '@0'), createStorage(), (url, options, calls) =>
    response(officialPayload({whitelist: calls.get.length === 3 ? [{ip:'203.0.113.0/24',slot:0}] : []})));
  assert.deepEqual(fixed.calls.get.map(call => call.url), [cfStatus, cf.calls.get[1].url + '&slot=0', cfStatus]);
  assert(fixed.result.ok);
  const auto = await send(target('自动', '123', '@0'), createStorage(), (url, options, calls) =>
    calls.get.length <= 2 ? response({}, 503) : response(officialPayload()));
  assert.deepEqual(auto.calls.get.map(call => call.url), [API_BASE + '/' + token, legacy, cfStatus]);
  assert.equal(auto.calls.post.length, 0);
  assert.equal(auto.result.ok, false);
  assert.equal((await send(target('124.221.69.228'), createStorage())).calls.get[0].url, legacy);
  assert.equal((await send(target('43.142.1.200'), createStorage(), () => response({}, 503))).calls.order.length, 1);
  assert.equal((await send(target('Cloudflare'), createStorage())).calls.order.length, 0);
  assert.equal((await send(target('自动', '123', '@0'), createStorage())).calls.post[0].url, API_BASE + '/' + token + '/add?slot=0');
  assert.equal((await send(token + ':invalid', createStorage())).calls.order.length, 0);
  const store = createStorage();
  assert.equal((await send(token, store, () => response({}, 429))).calls.get.length, 1);
  assert.equal((await send(target('自动', '123'), store)).calls.order.length, 0);
  const budget = OFFICIAL_STORAGE_KEY + ':budget';
  const full = createStorage({[budget]: JSON.stringify({writes: Array(10).fill(Math.floor(Date.now()/1000))})});
  assert.equal((await send(target('自动', '123'), full)).calls.order.length, 1);
  assert.equal((await send(token, createStorage(), undefined, () => response({}, 503))).calls.order.length, 2);
}

async function testHttpGetFailureNeverPosts() {
  const token = 'pgnfw_egern_http_failure_not_real';
  const { ctx, calls } = createContext({
    env: { PO0_FIREWALL_TOKENS: token },
    httpGet() { return response({ error: 'not exposed' }, 503); },
    httpPost() { throw new Error('HTTP GET failure must not POST'); },
  });
  const result = await runEgernReport(ctx);
  assert.equal(result.ok, false);
  assert.equal(calls.get.length, 2);
  assert.equal(calls.post.length, 0);
  assert.equal(visibleText(result).includes(token), false);
}

async function testUnexpectedErrorRedactsTokensAndBearer() {
  const token = 'pgnfw_egern_outer_exception_not_real';
  const bearer = 'egern-bearer-secret-not-real';
  const storage = createStorage();
  const originalSet = storage.set.bind(storage);
  storage.set = async (key, value) => {
    if (key === CONFIG_STORAGE_KEY) {
      throw new Error('unexpected ' + token + ' Authorization: Bearer ' + bearer);
    }
    return originalSet(key, value);
  };
  const { ctx, calls } = createContext({
    trigger: 'status',
    storage,
    env: { PO0_FIREWALL_TOKENS: token },
  });
  const result = await runEgernReport(ctx);
  const state = await storage.get(STATE_STORAGE_KEY);
  const lastError = await storage.get('po0-ssh-ip-report:last-error');
  const visible = visibleText({
    result,
    notifications: calls.notifications,
    logs: calls.logs,
    state,
    lastError,
  });
  assert.equal(visible.includes(token), false);
  assert.equal(visible.includes(bearer), false);
  assert.match(visible, /Bearer \[REDACTED\]/);
  assert.match(visible, /\[REDACTED\]/);
}

async function testMalformedAndDuplicateTokensFailClosed() {
  for (const value of [
    'pgnfw_egern_bad,pgnfw_egern_bad',
    'pgnfw_egern_bad@0,pgnfw_egern_bad@0',
    'pgnfw_egern_bad@0,pgnfw_egern_bad@1',
    'pgnfw_egern_bad@10',
  ]) {
    const { ctx, calls } = createContext({
      env: { PO0_FIREWALL_TOKENS: value },
      httpGet() { throw new Error('malformed token reached network'); },
    });
    const result = await runEgernReport(ctx);
    assert.equal(result.ok, false, value);
    assert.equal(calls.get.length, 0, value);
    assert.equal(calls.post.length, 0, value);
    assert.equal(visibleText(result).includes(value), false, value);
  }
}

async function testDuplicateNumericResponseSlotIsRejectedWithoutPost() {
  const token = 'pgnfw_egern_duplicate_slot_not_real';
  const { ctx, calls } = createContext({
    env: { PO0_FIREWALL_TOKENS: token },
    httpGet() {
      return response(officialPayload({ whitelist: [
        { ip: '203.0.113.10/24', slot: 0 },
        { ip: '198.51.100.20/24', slot: 0 },
      ] }));
    },
    httpPost() { throw new Error('invalid response must not POST'); },
  });
  const result = await runEgernReport(ctx);
  assert.equal(result.ok, false);
  assert.equal(calls.post.length, 0);
  assert.equal(visibleText(result).includes(token), false);
}

async function testMalformedOfficialPayloadFailsClosedWithoutPost() {
  const token = 'pgnfw_egern_bad_payload_not_real';
  for (const payload of [
    officialPayload({ currentIp: '203.0.113.10/32' }),
    officialPayload({ limit: 11 }),
    officialPayload({ whitelist: [{ ip: '203.0.113.10/24', slot: 7 }] }),
    { enabled: false, currentIp: '203.0.113.10/24', limit: 5, whitelist: [] },
  ]) {
    const { ctx, calls } = createContext({
      env: { PO0_FIREWALL_TOKENS: token },
      httpGet() { return response(payload); },
      httpPost() { throw new Error('malformed GET must not POST'); },
    });
    const result = await runEgernReport(ctx);
    assert.equal(result.ok, false);
    assert.equal(calls.get.length, 1);
    assert.equal(calls.post.length, 0);
    assert.equal(visibleText(result).includes(token), false);
  }
}

async function testSharedRunLockAcrossModesAndContexts() {
  const token = 'pgnfw_egern_shared_lock_not_real';
  const now = Date.now();
  globalThis.__PO0_EGERN_TEST_NOW = now;
  const gate = deferred();
  const entered = deferred();
  const storage = createStorage();
  let held = false;
  const statusRun = createContext({
    trigger: 'official firewall status',
    storage,
    env: { PO0_FIREWALL_TOKENS: token + '@0' },
    httpGet: async () => {
      if (!held) {
        held = true;
        entered.resolve();
        await gate.promise;
      }
      return response(officialPayload({
        whitelist: [{ ip: '203.0.113.10/24', slot: 0 }],
      }));
    },
    httpPost() {
      throw new Error('status must not POST');
    },
  });
  const runningStatus = runEgernReport(statusRun.ctx);
  await entered.promise;

  const runningForce = createContext({
    trigger: 'force',
    storage,
    env: { PO0_FIREWALL_TOKENS: token + '@0' },
    httpGet() {
      throw new Error('busy force must not GET');
    },
    httpPost() {
      throw new Error('busy force must not POST');
    },
  });
  const runningSchedule = createContext({
    trigger: 'schedule',
    storage,
    env: { PO0_FIREWALL_TOKENS: token + '@0' },
    httpGet() {
      throw new Error('busy schedule must not GET');
    },
    httpPost() {
      throw new Error('busy schedule must not POST');
    },
  });
  const [forceBusy, scheduleBusy] = await Promise.all([
    runEgernReport(runningForce.ctx),
    runEgernReport(runningSchedule.ctx),
  ]);
  assert.equal(forceBusy.status, 'busy', 'active status lock must block manual force');
  assert.equal(scheduleBusy.status, 'busy', 'active status lock must block scheduled run');
  assert.equal(runningForce.calls.get.length + runningForce.calls.post.length, 0);
  assert.equal(runningSchedule.calls.get.length + runningSchedule.calls.post.length, 0);

  gate.resolve();
  await runningStatus;
  assert.equal(await storage.get(REPORT_LOCK_KEY), null, 'completed status must release its owner lock');

  const forceAfterStatus = createContext({
    trigger: 'force',
    storage,
    env: { PO0_FIREWALL_TOKENS: token + '@0' },
    httpGet: async () => response(officialPayload({
      whitelist: [{ ip: '203.0.113.10/24', slot: 0 }],
    })),
    httpPost() {
      throw new Error('matching force must not POST');
    },
  });
  const forceResult = await runEgernReport(forceAfterStatus.ctx);
  assert.notEqual(forceResult.status, 'busy', 'force may run immediately after status completion');
  assert.equal(forceAfterStatus.calls.get.length, 1);

  const autoGate = deferred();
  const autoEntered = deferred();
  const autoStorage = createStorage();
  let autoHeld = false;
  const automaticRun = createContext({
    trigger: 'schedule',
    storage: autoStorage,
    env: { PO0_FIREWALL_TOKENS: token + '@0' },
    httpGet: async () => {
      if (!autoHeld) {
        autoHeld = true;
        autoEntered.resolve();
        await autoGate.promise;
      }
      return response(officialPayload({ whitelist: [] }));
    },
    httpPost: async () => response(officialPayload({
      whitelist: [{ ip: '203.0.113.10/24', slot: 0 }],
    })),
  });
  const runningAutomatic = runEgernReport(automaticRun.ctx);
  await autoEntered.promise;

  const runningStatusAfterAuto = createContext({
    trigger: 'status',
    storage: autoStorage,
    env: { PO0_FIREWALL_TOKENS: token + '@0' },
    httpGet() {
      throw new Error('busy status must not GET');
    },
    httpPost() {
      throw new Error('busy status must not POST');
    },
  });
  const statusBusy = await runEgernReport(runningStatusAfterAuto.ctx);
  assert.equal(statusBusy.type, 'widget', 'busy status must render a Widget DSL root');
  assert.match(visibleText(statusBusy), /正在上报/);
  assert.equal(runningStatusAfterAuto.calls.get.length + runningStatusAfterAuto.calls.post.length, 0);

  autoGate.resolve();
  await runningAutomatic;
  assert.equal(await autoStorage.get(REPORT_LOCK_KEY), null, 'completed scheduled run must release its owner lock');

  const statusAfterAutomatic = createContext({
    trigger: 'status',
    storage: autoStorage,
    env: { PO0_FIREWALL_TOKENS: token + '@0' },
    httpGet: async () => response(officialPayload({
      whitelist: [{ ip: '203.0.113.10/24', slot: 0 }],
    })),
    httpPost() {
      throw new Error('status must not POST');
    },
  });
  const statusResult = await runEgernReport(statusAfterAutomatic.ctx);
  assert.notEqual(statusResult.status, 'busy', 'status may run immediately after scheduled completion');
  assert.equal(statusAfterAutomatic.calls.get.length, 1);
}

async function testEgernLockExpiryAndOwnerReplacement() {
  const token = 'pgnfw_egern_lock_expiry_not_real';
  const now = Date.now();
  globalThis.__PO0_EGERN_TEST_NOW = now;
  const expiredStorage = createStorage({
    [REPORT_LOCK_KEY]: JSON.stringify({
      version: 1,
      owner: 'expired-owner',
      expiresAt: now - 1,
    }),
  });
  const expiredRun = createContext({
    trigger: 'force',
    storage: expiredStorage,
    env: { PO0_FIREWALL_TOKENS: token + '@0' },
    httpGet: async () => response(officialPayload({
      whitelist: [{ ip: '203.0.113.10/24', slot: 0 }],
    })),
    httpPost() {
      throw new Error('expired-lock run must not POST');
    },
  });
  const expiredResult = await runEgernReport(expiredRun.ctx);
  assert.notEqual(expiredResult.status, 'busy', 'expired lock must be recoverable');
  assert.equal(expiredRun.calls.get.length, 1);
  assert.equal(await expiredStorage.get(REPORT_LOCK_KEY), null, 'recovered expired lock must release after completion');

  let replaced = false;
  const raceStorage = createStorage();
  const originalSet = raceStorage.set;
  raceStorage.set = async (key, value) => {
    await originalSet(key, value);
    if (key === STATE_STORAGE_KEY && !replaced) {
      replaced = true;
      await originalSet(REPORT_LOCK_KEY, JSON.stringify({
        version: 1,
        owner: 'replacement-owner',
        expiresAt: now + 120000,
      }));
    }
  };
  const raceRun = createContext({
    trigger: 'official firewall status',
    storage: raceStorage,
    env: { PO0_FIREWALL_TOKENS: token + '@0' },
    httpGet: async () => response(officialPayload({
      whitelist: [{ ip: '203.0.113.10/24', slot: 0 }],
    })),
    httpPost() {
      throw new Error('status must not POST');
    },
  });
  await runEgernReport(raceRun.ctx);
  const replacement = JSON.parse(await raceStorage.get(REPORT_LOCK_KEY));
  assert.equal(replacement.owner, 'replacement-owner', 'old owner must not release a replacement lock');

  const blockedByReplacement = createContext({
    trigger: 'force',
    storage: raceStorage,
    env: { PO0_FIREWALL_TOKENS: token + '@0' },
    httpGet() {
      throw new Error('replacement lock must block GET');
    },
    httpPost() {
      throw new Error('replacement lock must block POST');
    },
  });
  const blockedResult = await runEgernReport(blockedByReplacement.ctx);
  assert.equal(blockedResult.status, 'busy', 'replacement owner lock must remain active');
  assert.equal(blockedByReplacement.calls.get.length + blockedByReplacement.calls.post.length, 0);
}


async function testIndependentOfficialDueUsesLastAttemptAndManualBypassesDue() {
  const token = 'pgnfw_egern_due_not_real';
  const storage = createStorage();
  let getCount = 0;
  const get = () => {
    getCount += 1;
    return response(officialPayload({ whitelist: [{ ip: '203.0.113.10/24', slot: null }] }));
  };

  globalThis.__PO0_EGERN_TEST_NOW = 1000000000;
  await runEgernReport(createContext({ trigger: 'generic manual now', env: { PO0_FIREWALL_TOKENS: token }, storage, httpGet: get }).ctx);
  assert.equal(getCount, 1);
  const first = await officialStateOf(storage);
  assert.equal(first.lastAttemptAt, new Date(1000000000).toISOString());

  globalThis.__PO0_EGERN_TEST_NOW = 1000100000;
  const scheduled = createContext({ trigger: 'schedule', env: { PO0_FIREWALL_TOKENS: token }, storage, httpGet: get });
  await runEgernReport(scheduled.ctx);
  assert.equal(getCount, 1);

  globalThis.__PO0_EGERN_TEST_NOW = 1000600000;
  await runEgernReport(createContext({ trigger: 'schedule', env: { PO0_FIREWALL_TOKENS: token }, storage, httpGet: get }).ctx);
  assert.equal(getCount, 2);

  globalThis.__PO0_EGERN_TEST_NOW = 1000600001;
  await runEgernReport(createContext({ trigger: 'generic manual now', env: { PO0_FIREWALL_TOKENS: token }, storage, httpGet: get }).ctx);
  assert.equal(getCount, 3);
  await runEgernReport(createContext({ trigger: 'force', env: { PO0_FIREWALL_TOKENS: token }, storage, httpGet: get }).ctx);
  assert.equal(getCount, 4);
  delete globalThis.__PO0_EGERN_TEST_NOW;
}

async function testSsidSkipsOfficialAndExistingSshTogether() {
  const token = 'pgnfw_egern_ssid_not_real';
  const { ctx, calls, storage } = createContext({
    trigger: 'schedule',
    ssid: 'HomeWiFi',
    env: {
      PO0_FIREWALL_TOKENS: token,
      PO0_HOST: 'po0.example.com',
      SSH_REPORT_TOKEN: 'ssh-token-not-real',
      PO0_PASSWORD: 'password-not-real',
      SKIP_WIFI_SSIDS: 'HomeWiFi',
      IP_CHECK_URLS: 'https://example.com/ip',
    },
    httpGet() { throw new Error('SSID skip must not HTTP'); },
    sshConnect() { throw new Error('SSID skip must not SSH'); },
  });
  const result = await runEgernReport(ctx);
  assert.equal(result.skipped, true);
  assert.equal(result.skipType, 'wifi-ssid');
  assert.equal(calls.get.length, 0);
  assert.equal(calls.post.length, 0);
  assert.equal(calls.ssh, 0);
  assert.equal((await storage.get(OFFICIAL_STORAGE_KEY)), null);
}

function testEgernTimeoutBudget() {
  assert.equal((yamlSource.match(/timeout: 90/g) || []).length, 7);
  assert.equal((yamlSource.match(/timeout: 30/g) || []).length, 0);
}

function testEgernWidgetBindingsStayCompatible() {
  const widgets = yamlSource.slice(yamlSource.indexOf('\nwidgets:'));
  assert(widgets.includes('name: PO0 防火墙状态'));
  assert(widgets.includes('script_name: PO0 防火墙状态'));
  assert(yamlSource.includes('      name: PO0 防火墙状态'));
  for (const removed of ['PO0 SSH 上报状态', '强制上报 PO0 防火墙', 'PO0 防火墙本机设备 ID']) {
    assert(!yamlSource.includes('      name: ' + removed), 'redundant entries must not be republished');
  }
  assert(!yamlSource.includes('  - http_request:'));
  assert.equal((widgets.match(/  - name:/g) || []).length, 1, 'the module must publish exactly one widget');
  assert(!yamlSource.includes('name: 切换'), 'published UI must use explicit enable/disable actions');
}

function testEgernScriptCopiesStaySynchronized() {
  assert.equal(compatibilitySource, source);
  assert.equal(compatibilityYaml, yamlSource);
  assert.equal(previousScript, source);
  assert.equal(previousYaml, yamlSource);
  const urls = [...yamlSource.matchAll(/script_url: "([^"]+)"/g)].map(match => match[1]);
  assert.equal(urls.length, 12);
  assert(urls.every(url => url === 'https://raw.githubusercontent.com/SchweppesSoda/VPS-Toolkit/main/scripts/po0/nftables/clients/egern/po0-firewall.js?v=20261218-beacon-16'));
}


async function testSavedSlotSurvivesSyncedEnvironment() {
  const token = 'pgnfw_device_local_mock';
  const storage = createStorage({
    [CONFIG_STORAGE_KEY]: JSON.stringify({ version: 1, values: { PO0_FIREWALL_TOKENS: token + '@0' } }),
    'po0-ssh-ip-report:device-id': 'this-iphone',
  });
  const run = createContext({ storage, env: { PO0_FIREWALL_TOKENS: 'pgnfw_other_device_mock@4', DEVICE_ID_SETUP: 'other-ipad' } });
  await runEgernReport(run.ctx);
  assert.equal(run.calls.get[0].url, API_BASE + '/' + token);
  assert.equal(run.calls.post[0].url, API_BASE + '/' + token + '/add?slot=0');
  assert.equal(await storage.get('po0-ssh-ip-report:device-id'), 'this-iphone');
  assert.equal(JSON.parse(await storage.get(CONFIG_STORAGE_KEY)).values.PO0_FIREWALL_TOKENS, token + '@0');
}


async function testFlexibleOfficialSeparators() {
  const { ctx, calls, storage } = createContext({
    env: { PO0_FIREWALL_TOKENS: ' ,pgnfw_a@0 pgnfw_b@1\npgnfw_c@2; pgnfw_d@3,pgnfw_e@4;pgnfw_f, ' },
    trigger: '保存本机 PO0 官方防火墙配置',
  });
  const result = await runEgernReport(ctx);
  assert.ok(JSON.parse(await storage.get(CONFIG_STORAGE_KEY)).values.PO0_FIREWALL_TOKENS.includes('pgnfw_f'));
  assert.equal(calls.get.length, 0);
  assert.equal(calls.post.length, 0);
}

async function checkIndependentChannelControlsAndNames(actionNames) {
  const values = { PO0_HOST: 'po0.example.com', SSH_REPORT_TOKEN: 'ssh-fixture', PO0_PASSWORD: 'password-fixture', IP_CHECK_URLS: 'https://example.com/ip', SKIP_WIFI_SSIDS: 'HomeWiFi', PO0_FIREWALL_TOKENS: 'pgnfw_first,pgnfw_second', PO0_FIREWALL_NAMES: '家庭;办公室', TTL_SECONDS: '7200' };
  const storage = createStorage({ [CONFIG_STORAGE_KEY]: JSON.stringify({ version: 1, values }) });
  const commands = [];
  const call = async (trigger, overrides = {}, ssid = '') => {
    const env = { IP_CHECK_URLS: 'https://example.com/ip', SKIP_WIFI_SSIDS: 'HomeWiFi', ...overrides };
    const fixture = createContext({ storage, trigger: actionNames[trigger] || trigger, env, ssid,
      httpGet(url) { return url.includes('/api/firewall/') ? response(officialPayload({ whitelist: [{ ip: '203.0.113.10/24', slot: 0 }] })) : response({ ip: '203.0.113.50' }); },
      sshConnect() { return { async exec(command) { commands.push(command); return { code: 0, stdout: 'SSH OK' }; }, async close() {} }; },
    });
    const result = await runEgernReport(fixture.ctx);
    return { ...fixture, result };
  };
  let action = await call('保存本机 PO0 官方防火墙配置', { PO0_FIREWALL_TOKENS: 'pgnfw_second,pgnfw_first@0' });
  assert.equal(action.calls.get.length, 0);
  assert.equal(JSON.parse(await storage.get(CONFIG_STORAGE_KEY)).values.PO0_FIREWALL_NAMES, '办公室;家庭');
  assert.equal(JSON.parse(await storage.get(CONFIG_STORAGE_KEY)).values.TTL_SECONDS, '7200');
  action = await call('切换自建 PO0 自动上报');
  assert.equal(action.calls.get.length, 0);
  let report = await call('schedule');
  assert.equal(report.calls.ssh, 0);
  assert.equal(report.calls.get.length, 2);
  assert.deepEqual((await officialStateOf(storage)).entries.map(x => x.name), ['办公室', '家庭']);
  await call('切换官方防火墙自动上报');
  report = await call('schedule');
  assert.equal(report.calls.get.length, 0);
  assert.equal(report.calls.ssh, 0);
  report = await call('仅自建 PO0 立即上报');
  assert.equal(report.calls.ssh, 1);
  assert(!report.calls.get.some(x => x.url.includes('/api/firewall/')));
  assert(commands[0].includes("'7200'"), 'existing custom SSH TTL must still enter the original command');
  report = await call('仅官方防火墙立即上报', {}, 'HomeWiFi');
  assert.equal(report.calls.ssh, 0);
  assert.equal(report.calls.get.length, 2, 'official-only force must bypass disabled automatic flags and SSID');
  await call('切换自建 PO0 自动上报');
  report = await call('schedule', {}, 'HomeWiFi');
  assert.equal(report.calls.get.length, 0, 'SSID must still guard the active Worker lane');
  await call('清除本机自建 PO0 配置');
  let saved = JSON.parse(await storage.get(CONFIG_STORAGE_KEY)).values;
  assert.equal(saved.PO0_HOST, undefined);
  assert.equal(saved.PO0_FIREWALL_TOKENS, 'pgnfw_second,pgnfw_first@0');
  assert.equal(saved.SKIP_WIFI_SSIDS, undefined, 'SSID comes from module parameters');
  report = await call('schedule', values);
  assert.equal(report.calls.ssh, 0, 'synced env must not restore cleared SSH credentials');
  await call('清除本机全部 PO0 上报配置');
  report = await call('schedule', values);
  assert.equal(report.calls.get.length, 0, 'clear-all must not bootstrap again from synced env');
  const view = await call('查看本机上报设置');
  assert.equal(view.calls.get.length, 0);
  assert.equal(view.calls.ssh, 0);
}

function publishedActions() {
  return [...yamlSource.matchAll(/^  - (generic|schedule|network):\r?\n      name: ([^\r\n]+)/gm)]
    .map(match => ({ type: match[1], name: match[2] }));
}

function nativeActionFixture(action, overrides = {}) {
  const fixture = createContext(overrides);
  // Use the documented native context, not invented trigger/type properties.
  delete fixture.ctx.name;
  delete fixture.ctx.trigger;
  fixture.ctx.script = { name: action.name };
  if (action.type === 'schedule') fixture.ctx.cron = '*/10 * * * *';
  return fixture;
}

const actionValues = {
  PO0_FIREWALL_TOKENS: 'pgnfw_action_fixture@0', PO0_FIREWALL_NAMES: '官方测试目标',
  SSH_REPORT_TARGETS: 'phone-source|po0.example.com||||ssh-action-fixture|audit-note|7200',
  PO0_PASSWORD: 'mock-password', IP_CHECK_URLS: 'https://example.com/ip',
  SKIP_WIFI_SSIDS: 'HomeWiFi', WORKER_AUTO_ENABLED: 'false', OFFICIAL_AUTO_ENABLED: 'false',
};

function actionHttpGet(url) {
  return url.includes('/api/firewall/')
    ? response(officialPayload({ whitelist: [{ ip: '203.0.113.10/24', slot: 0 }] }))
    : response({ ip: '203.0.113.50' });
}

async function testNetworkChangesBypassOptionalTimer() {
  for (const enabled of ['true', 'false']) {
    const storage = createStorage();
    const env = { OFFICIAL_INTERVAL_SECONDS: '900', OFFICIAL_TIMER_ENABLED: enabled };
    const get = () => response(officialPayload({ whitelist: [{ ip: '203.0.113.10/24', slot: null }] }));
    globalThis.__PO0_EGERN_TEST_NOW = 1000000000;
    await runEgernReport(createContext({ storage, env, httpGet: get }).ctx);
    globalThis.__PO0_EGERN_TEST_NOW += 600000;
    const early = createContext({ storage, env, trigger: 'schedule', httpGet: get });
    await runEgernReport(early.ctx);
    assert.equal(early.calls.get.length, 0, 'custom 900s timer must not fire at 600s');
    globalThis.__PO0_EGERN_TEST_NOW += 400000;
    const due = createContext({ storage, env, trigger: 'schedule', httpGet: get });
    await runEgernReport(due.ctx);
    assert.equal(due.calls.get.length, enabled === 'true' ? 1 : 0, 'timer can be disabled');
    globalThis.__PO0_EGERN_TEST_NOW += 1;
    const network = createContext({ storage, env, trigger: 'network', httpGet: get });
    await runEgernReport(network.ctx);
    assert.equal(network.calls.get.length, 1, 'network event must bypass timer interval and timer disable');
  }
  delete globalThis.__PO0_EGERN_TEST_NOW;
}


async function testInlineOfficialTargetsPersistAndMatchNames() {
  const storage = createStorage();
  const env = { PO0_FIREWALL_TOKENS: 'pgnfw_inline_one@0 | 手机 | 600\npgnfw_inline_two@2|Office Firewall|0' };
  const save = createContext({ storage, env, trigger: '保存本机 PO0 官方防火墙配置' });
  const result = await runEgernReport(save.ctx);
  assert.match(visibleText(result), /手机/);
  assert.match(visibleText(result), /Office Firewall/);
  assert.match(visibleText(result), /指定槽位 #/);
  assert.equal(save.calls.get.length + save.calls.post.length, 0);
  let values = JSON.parse(await storage.get(CONFIG_STORAGE_KEY)).values;
  assert.equal(values.PO0_FIREWALL_NAMES, '手机;Office Firewall');
  assert.equal(values.PO0_FIREWALL_TOKENS, 'pgnfw_inline_one@0||600\npgnfw_inline_two@2||0');
  const synced = createContext({ storage, trigger: 'PO0 防火墙上报状态', widgetFamily: 'systemLarge',
    env: { PO0_FIREWALL_TOKENS: 'pgnfw_inline_two@4|Office New|60\npgnfw_inline_one@3|手机新名|0' },
    httpGet(url) { return response(officialPayload({ whitelist: [{ ip: '203.0.113.10/24', slot: url.endsWith('one') ? 0 : 2 }] })); },
  });
  const widget = await runEgernReport(synced.ctx);
  assert.match(visibleText(widget), /手机新名/); assert.match(visibleText(widget), /Office New/);
  assert.equal(synced.calls.get.length, 2); assert.equal(synced.calls.post.length, 0);
  assert.deepEqual(JSON.parse(await storage.get(CONFIG_STORAGE_KEY)).values, values, 'sync only changes display, never saved credentials/slots/timers');
  for (const entry of await officialStateOf(storage).then(state => state.entries)) assert(!visibleText(entry).includes('pgnfw_'));
  const clear = createContext({ storage, trigger: '保存本机 PO0 官方防火墙配置', env: { PO0_FIREWALL_TOKENS: '', PO0_FIREWALL_NAMES: '-' } });
  await runEgernReport(clear.ctx);
  assert.equal(JSON.parse(await storage.get(CONFIG_STORAGE_KEY)).values.PO0_FIREWALL_NAMES, undefined);
  assert.equal(JSON.parse(await storage.get(CONFIG_STORAGE_KEY)).values.PO0_FIREWALL_TOKENS, values.PO0_FIREWALL_TOKENS);
  const rename = createContext({ storage, trigger: '保存本机 PO0 官方防火墙配置', env: { PO0_FIREWALL_TOKENS: '', PO0_FIREWALL_NAMES: '甲;乙' } });
  await runEgernReport(rename.ctx);
  const reorder = createContext({ storage, trigger: '保存本机 PO0 官方防火墙配置', env: { PO0_FIREWALL_TOKENS: 'pgnfw_inline_two@3||1200;pgnfw_inline_one@0||0' } });
  await runEgernReport(reorder.ctx);
  values = JSON.parse(await storage.get(CONFIG_STORAGE_KEY)).values;
  assert.equal(values.PO0_FIREWALL_NAMES, '乙;甲', 'blank inline names follow account identity');
}

async function testInlineOfficialTargetValidation() {
  for (const [row, expected] of [
    ['pgnfw_invalid@0|名称|59', /间隔参数无效/],
    ['pgnfw_invalid@0|名称|86401', /间隔参数无效/],
    ['pgnfw_invalid@0|名称|ttl=abc', /格式/],
    ['pgnfw_invalid@0|家庭|interval=59', /间隔参数无效/],
    ['pgnfw_invalid@0|家庭|interval=86401', /间隔参数无效/],
    ['pgnfw_invalid@0|家庭|timer=maybe', /定时参数无效/],
    ['pgnfw_invalid@0|家庭|interval=600|interval=900', /不能重复/],
    ['pgnfw_invalid@0|名称|foo=bar', /格式/],
    ['pgnfw_invalid@0|家庭\npgnfw_invalid@2|重复', /重复/],
  ]) {
    const fixture = createContext({ env: { PO0_FIREWALL_TOKENS: row }, trigger: '保存本机 PO0 官方防火墙配置' });
    const result = await runEgernReport(fixture.ctx);
    assert.match(visibleText(result), expected);
    assert.doesNotMatch(visibleText(result), /pgnfw_invalid/);
    assert.equal(fixture.calls.get.length + fixture.calls.post.length, 0);
    assert.equal(await fixture.storage.get(CONFIG_STORAGE_KEY), null);
  }
  const run = createContext({ env: { PO0_FIREWALL_TOKENS: 'pgnfw_invalid|名称|59' } });
  assert.match(visibleText(await runEgernReport(run.ctx)), /上报间隔/);
  assert.equal(run.calls.get.length + run.calls.post.length, 0);
}

async function testPerAccountOfficialTimersAndReadonlyState() {
  const storage = createStorage();
  // Old inline interval/disabled flags cannot override the live channel setting.
  const env = { PO0_FIREWALL_TOKENS: 'pgnfw_fast|快|600\npgnfw_slow|慢|900\npgnfw_network|切网|0', OFFICIAL_INTERVAL_SECONDS: '900' };
  const accounts = ['pgnfw_fast', 'pgnfw_slow', 'pgnfw_network'];
  const hit = () => response(officialPayload({ whitelist: [{ ip: '203.0.113.10/24', slot: null }] }));
  async function runAt(seconds, trigger = 'schedule', overrides = {}) {
    globalThis.__PO0_EGERN_TEST_NOW = 1000000000 + seconds * 1000;
    const run = createContext({ storage, env: { ...env, ...overrides }, trigger, httpGet: hit });
    await runEgernReport(run.ctx);
    return run.calls.get.map(call => call.url.slice(API_BASE.length + 1));
  }
  assert.deepEqual(await runAt(0), accounts);
  assert.deepEqual(await runAt(600), []);
  const before = (await officialStateOf(storage)).entries.map(entry => entry.lastAttemptAt);
  assert.deepEqual(await runAt(700, 'PO0 官方防火墙状态（只读）'), accounts);
  assert.deepEqual((await officialStateOf(storage)).entries.map(entry => entry.lastAttemptAt), before);
  assert.deepEqual(await runAt(900), accounts);
  assert.deepEqual(await runAt(1500, 'schedule', {OFFICIAL_INTERVAL_SECONDS:'600'}), accounts, 'live interval change applies without save');
  assert.deepEqual(await runAt(2500, 'schedule', {OFFICIAL_TIMER_ENABLED:'false'}), []);
  assert.deepEqual(await runAt(2501, 'network', {OFFICIAL_TIMER_ENABLED:'false'}), accounts);
  const values = JSON.parse(await storage.get(CONFIG_STORAGE_KEY)).values;
  assert.equal(values.OFFICIAL_INTERVAL_SECONDS, undefined);
  assert.equal(values.OFFICIAL_TIMER_ENABLED, undefined);
}


async function testLegacyAccountTimesAndNewTarget() {
  const storage = createStorage();
  const env = { PO0_FIREWALL_TOKENS: 'pgnfw_existing@0|已有|interval=900', OFFICIAL_INTERVAL_SECONDS: '900' };
  globalThis.__PO0_EGERN_TEST_NOW = 1000000000;
  await runEgernReport(createContext({ storage, env }).ctx);
  const legacy = await officialStateOf(storage);
  for (const entry of legacy.entries) delete entry.lastAttemptAt;
  await storage.set(OFFICIAL_STORAGE_KEY, JSON.stringify(legacy));
  globalThis.__PO0_EGERN_TEST_NOW += 600000;
  const early = createContext({ storage, env, trigger: 'schedule' });
  await runEgernReport(early.ctx);
  assert.equal(early.calls.get.length, 0, 'legacy entries inherit the previous channel attempt time');
  const save = createContext({ storage, trigger: '保存本机 PO0 官方防火墙配置', env: { PO0_FIREWALL_TOKENS: env.PO0_FIREWALL_TOKENS + '\npgnfw_added@2|新增|interval=900' } });
  await runEgernReport(save.ctx);
  const added = createContext({ storage, env: {OFFICIAL_INTERVAL_SECONDS: '900'}, trigger: 'schedule', httpPost(url, options) {
    assert.equal(url, API_BASE + '/pgnfw_added/add?slot=2');
    assert.equal(options.body, undefined, 'local name/timer settings must not be sent to the API');
    return response(officialPayload({ whitelist: [{ ip: '203.0.113.10/24', slot: 2 }] }));
  } });
  await runEgernReport(added.ctx);
  assert.deepEqual(added.calls.get.map(call => call.url), [API_BASE + '/pgnfw_added'], 'new target must not wait for another account timer');
  globalThis.__PO0_EGERN_TEST_NOW += 300000;
  const existing = createContext({ storage, env: {OFFICIAL_INTERVAL_SECONDS: '900'}, trigger: 'schedule' });
  await runEgernReport(existing.ctx);
  assert.deepEqual(existing.calls.get.map(call => call.url), [API_BASE + '/pgnfw_existing']);
}


async function testOfficialIntervalDefaultsAndLegacyAlias() {
  for (const [row, normalized] of [
    ['pgnfw_simple@0|显示名称|600', 'pgnfw_simple@0||600'],
    ['pgnfw_simple@0|显示名称|ttl=600', 'pgnfw_simple@0||600'],
    ['pgnfw_simple@0|显示名称|0', 'pgnfw_simple@0||0'],
    ['pgnfw_simple@0|显示名称', 'pgnfw_simple@0'],
    ['pgnfw_simple@0|显示名称|', 'pgnfw_simple@0'],
    ['pgnfw_simple@0|显示名称|interval=900|timer=true', 'pgnfw_simple@0||900'],
    ['pgnfw_simple@0|显示名称|interval=900|timer=false', 'pgnfw_simple@0||0'],
  ]) {
    const save = createContext({ trigger: '保存本机 PO0 官方防火墙配置', env: { PO0_FIREWALL_TOKENS: row } });
    const result = await runEgernReport(save.ctx);
    const values = JSON.parse(await save.storage.get(CONFIG_STORAGE_KEY)).values;
    assert.equal(values.PO0_FIREWALL_TOKENS, normalized);
    assert.equal(values.PO0_FIREWALL_NAMES, '显示名称');
    assert.doesNotMatch(visibleText(result), /interval=|timer=/);
    if (!normalized.includes('||')) assert.match(visibleText(result), /指定槽位 #/);
    assert.equal(save.calls.get.length + save.calls.post.length, 0);
  }
  const env = { PO0_FIREWALL_TOKENS: 'pgnfw_period|显示名称|43200', OFFICIAL_INTERVAL_SECONDS: '43200' };
  const storage = createStorage();
  globalThis.__PO0_EGERN_TEST_NOW = 1000000000;
  const first = createContext({ env, storage, trigger: 'schedule' });
  await runEgernReport(first.ctx);
  assert.equal(first.calls.get.length, 1);
  assert.equal(first.calls.post[0].url, API_BASE + '/pgnfw_period/add');
  assert.equal(first.calls.post[0].options.body, undefined, 'TTL controls only the client period');
  globalThis.__PO0_EGERN_TEST_NOW += 600000;
  const early = createContext({ env, storage, trigger: 'schedule' });
  await runEgernReport(early.ctx);
  assert.equal(early.calls.get.length, 0);
  globalThis.__PO0_EGERN_TEST_NOW += 42600000;
  const due = createContext({ env, storage, trigger: 'schedule' });
  await runEgernReport(due.ctx);
  assert.equal(due.calls.get.length, 1, 'plain TTL seconds must actually control the report interval');
}


async function testOfficialNetworkTargets() {
  const token='pgnfw_network_fixture';
  const env={PO0_FIREWALL_TOKENS:token+'@1|蜂窝标签|600', PO0_FIREWALL_WIFI_TOKENS:token+'|Wi-Fi 标签|900', OFFICIAL_NETWORK_TARGETS_ENABLED:'true'};
  const store=createStorage();
  const invoke=async (name, network='wifi', overrides={})=>{
    const input={OFFICIAL_NETWORK_TARGETS_ENABLED:'true', OFFICIAL_INTERVAL_SECONDS:'900', ...overrides};
    const run=createContext({trigger:name,env:input,storage:store,ssid:network==='wifi'?'Cafe':'',httpPost(url){
      const slot=new URL(url).searchParams.get('slot');
      return response(officialPayload({whitelist:[{ip:'203.0.113.10/24',slot:slot===null?null:Number(slot)}]}));
    }});
    run.ctx.env=input;
    if(network==='cellular')run.ctx.device.cellular={carrier:'Test',radio:'NR'};
    run.result=await runEgernReport(run.ctx);
    return run;
  };
  let run=await invoke('官方防火墙 · 保存配置','wifi',env);
  assert.equal(run.calls.get.length+run.calls.post.length,0);
  const snapshot=await store.get(CONFIG_STORAGE_KEY);
  const values=JSON.parse(snapshot).values;
  assert.equal(values.PO0_FIREWALL_WIFI_TOKENS,token+'||900');
  assert.equal(values.PO0_FIREWALL_WIFI_NAMES,'Wi-Fi 标签');
  run=await invoke('schedule','cellular');
  assert(run.calls.post[0].url.endsWith('?slot=1'));
  run=await invoke('schedule','wifi',{PO0_FIREWALL_WIFI_TOKENS:'pgnfw_other@4'});
  assert(run.calls.post[0].url.endsWith('/add'));
  assert.equal(run.result.official.entries[0].name,'Wi-Fi 标签');
  assert.equal(await store.get(CONFIG_STORAGE_KEY),snapshot);
  run=await invoke('schedule');
  assert.equal(run.calls.get.length,0,'same network uses interval');
  run=await invoke('schedule','cellular');
  assert(run.calls.post[0].url.endsWith('?slot=1'));
  run=await invoke('查询官方白名单');
  assert.equal(run.calls.post.length,0);
  run=await invoke('schedule');
  assert.equal(run.calls.post.length,1,'read-only after switching cannot advance due');
  run=await invoke('强制上报 PO0 防火墙','unknown');
  assert.equal(run.calls.get.length+run.calls.post.length,0);
  assert.match(JSON.stringify(run.result),/无法识别当前网络/);
  await invoke('官方防火墙 · 保存配置','wifi',{PO0_FIREWALL_WIFI_TOKENS:token+'@4|Wi-Fi 固定|120'});
  run=await invoke('schedule');
  assert(run.calls.post[0].url.endsWith('?slot=4'),'preserve explicit Wi-Fi fixed slot');
  const valid=await store.get(CONFIG_STORAGE_KEY);
  await invoke('官方防火墙 · 保存配置','wifi',{PO0_FIREWALL_WIFI_TOKENS:token+'@0,'+token+'@1'});
  assert.equal(await store.get(CONFIG_STORAGE_KEY),valid,'reject duplicates within Wi-Fi list');
  await invoke('官方防火墙 · 保存配置','wifi',{OFFICIAL_NETWORK_TARGETS_ENABLED:'false'});
  run=await invoke('强制上报 PO0 防火墙','wifi',{OFFICIAL_NETWORK_TARGETS_ENABLED:'false'});
  assert(run.calls.post[0].url.endsWith('?slot=1'));
  assert.equal(JSON.parse(await store.get(CONFIG_STORAGE_KEY)).values.PO0_FIREWALL_WIFI_TOKENS,token+'@4||120');
}

async function testWidgetIgnoresRetiredSettings() {
  const values = { PO0_FIREWALL_TOKENS:'pgnfw_retirement_fixture@0',PO0_FIREWALL_NAMES:'保留名称',OFFICIAL_AUTO_ENABLED:'false',SSH_REPORT_TARGETS:'invalid-old',PO0_PASSWORD:'retired-secret',TTL_SECONDS:'7200' };
  const raw=JSON.stringify({version:1,values});
  const storage=createStorage({[CONFIG_STORAGE_KEY]:raw});
  const {ctx,calls}=createContext({storage,widgetFamily:'medium',trigger:'PO0 防火墙上报状态',env:{OFFICIAL_INTERVAL_SECONDS:'1200'}});
  const widget=await runEgernReport(ctx);
  assert.equal(widget.type,'widget'); assert(calls.get.length>0); assert.equal(calls.ssh,0);
  const visible=JSON.stringify(widget); assert(visible.includes('保留名称')); assert(!visible.includes('自建')); assert(!visible.includes('retired-secret')); assert(!visible.includes('pgnfw_'));
  assert.equal(await storage.get(CONFIG_STORAGE_KEY), raw);
  const again=createContext({storage,trigger:'network',env:{OFFICIAL_INTERVAL_SECONDS:'1200'}});
  await runEgernReport(again.ctx); assert.equal(again.calls.get.length,0,'disabled automatic choice persists');
  assert.equal(await storage.get(CONFIG_STORAGE_KEY+':pre-retirement-v1'),null);
  const retired=createContext({storage,trigger:'仅自建防火墙强制上报'}); await runEgernReport(retired.ctx); assert.equal(retired.calls.get.length,0); assert.equal(retired.calls.ssh,0);
  const clear=createContext({storage,trigger:'清除本机 PO0 官方防火墙 Token'}); await runEgernReport(clear.ctx);
  const synced=createContext({storage,widgetFamily:'medium',env:values}); await runEgernReport(synced.ctx); assert.equal(synced.calls.get.length,0,'clear cannot be undone by sync');
}

async function testWidgetAccountDetailsAcrossSizes() {
  for (const [family, count, shown] of [['systemSmall', 3, 2], ['systemMedium', 4, 3], ['systemLarge', 7, 3]]) {
    const tokens = Array.from({ length: count }, (_, index) => `pgnfw_widget_detail_${index}_not_real@0|账号${index + 1}`);
    const { ctx, calls } = createContext({
      widgetFamily: family, ssid: 'CafeWiFi',
      env: { PO0_FIREWALL_TOKENS: tokens.join(';') },
      httpGet: () => response(officialPayload({ whitelist: [{ ip: '203.0.113.10/24', slot: 2 }] })),
    });
    const widget = await runEgernReport(ctx);
    const text = visibleText(widget);
    for (let index = 1; index <= shown; index++) assert(text.includes(`账号${index}`));
    assert(!text.includes(`账号${shown + 1}`));
    assert.match(text, family === 'systemLarge' ? /共用 #3 · 占用 1\/5/ : /"#3 · 1\/5"/, 'each visible account keeps its covered slot and quota');
    assert.match(text, new RegExp(count + '/' + count + ' 已放行'));
    assert.match(text, /CafeWiFi/);
    assert.match(text, /203\.0\.113\.10/);
    assert.match(text, new RegExp('另 ' + (count - shown) + ' 个账号'));
    assert.doesNotMatch(text, /pgnfw_|自建|Worker|SSH|TTL/);
    assert.equal(calls.get.length, count);
    assert.equal(calls.post.length, 0, 'layout must preserve GET-first shared coverage');
  }
}

async function testWidgetExpandedDetailsAndUnknownQuota() {
  const success = createContext({
    widgetFamily: 'systemLarge',
    httpGet: () => response(officialPayload({ whitelist: [{ ip: '203.0.113.10/24', slot: 3 }] })),
  });
  const successWidget = await runEgernReport(success.ctx);
  const text = visibleText(successWidget);
  assert.match(text, /槽位 #4/, 'automatic accounts show the actual assigned slot');
  const cells = widgetSlotCells(successWidget);
  assert.deepEqual(cells.map(cell => [cell.label, cell.state]), [['1', 'empty'], ['2', 'empty'], ['3', 'empty'], ['4', 'current'], ['5', 'empty']]);
  assert.equal(cells[3].detail, '203.0.113.10', 'the one-account list pairs the slot with its whitelist network');
  assert(widgetNodes(successWidget).some(node => node.type === 'text' && /^\d{2}:\d{2}$/.test(node.text)), 'the check time stays visible');
  const failure = createContext({
    widgetFamily: 'systemLarge',
    httpGet: () => response({}, 503),
  });
  const failed = visibleText(await runEgernReport(failure.ctx));
  assert.match(failed, /1 个账号异常/);
  assert.match(failed, /检查失败/);
  assert.match(failed, /HTTP 503/);
  assert.match(failed, /占用未知/);
  assert.doesNotMatch(failed, /占用 0\/0|pgnfw_/);
  assert.equal(failure.calls.post.length, 0);

  const empty = createContext({ widgetFamily: 'systemSmall', env: { PO0_FIREWALL_TOKENS: '' } });
  const emptyText = visibleText(await runEgernReport(empty.ctx));
  assert.match(emptyText, /尚未配置账号/);
  assert.match(emptyText, /保存配置/);
  assert.equal(empty.calls.get.length + empty.calls.post.length, 0);
}

async function testWidgetLatestCheckAndDifferentExits() {
  const storage = createStorage();
  globalThis.__PO0_EGERN_TEST_NOW = Date.parse('2026-09-08T01:00:00Z');
  await runEgernReport(createContext({ storage }).ctx);
  globalThis.__PO0_EGERN_TEST_NOW += 3600000;
  const failure = createContext({ storage, widgetFamily: 'systemMedium', httpGet: () => response({}, 503) });
  const widget = await runEgernReport(failure.ctx);
  const expectedTime = new Date(globalThis.__PO0_EGERN_TEST_NOW).toLocaleTimeString('zh-CN', { hour: '2-digit', minute: '2-digit', hour12: false });
  assert.deepEqual(widgetNodes(widget).filter(node => node.type === 'text' && /^\d{2}:\d{2}$/.test(node.text)).map(node => node.text), [expectedTime], 'latest failed check must not display the older success time');
  const mixed = createContext({
    widgetFamily: 'systemLarge',
    env: { PO0_FIREWALL_TOKENS: 'pgnfw_exit_a_not_real@0|出口甲;pgnfw_exit_b_not_real@0|出口乙' },
    httpGet(url) {
      const currentIp = url.includes('exit_a') ? '203.0.113.10/24' : '198.51.100.20/24';
      return response(officialPayload({ currentIp, whitelist: [{ ip: currentIp, slot: 0 }] }));
    },
  });
  const text = visibleText(await runEgernReport(mixed.ctx));
  assert.match(text, /多个出口/);
  assert.match(text, /203\.0\.113\.10/);
  assert.match(text, /198\.51\.100\.20/);
}

async function testWidgetUsesSpaceAndSeparatesWhitelistRows() {
  const nodesOf = node => [node, ...(node.children || []).flatMap(nodesOf)];
  const whitelist = [
    { slot: 0, ip: '203.0.113.10/24' }, { slot: 1, ip: '198.51.100.20/24' },
    { slot: 2, ip: '192.0.2.30/24' }, { slot: 3, ip: '192.0.2.40/24' }, { slot: 4, ip: '192.0.2.50/24' },
  ];
  for (const family of ['systemSmall', 'systemMedium', 'systemLarge']) {
    for (const count of [1, 2]) {
      const { ctx, calls } = createContext({
        widgetFamily: family,
        env: { PO0_FIREWALL_TOKENS: Array.from({ length: count }, (_, index) => `pgnfw_layout_${index}_not_real@0`).join(';') },
        httpGet: () => response(officialPayload({ whitelist })),
      });
      const widget = await runEgernReport(ctx);
      const nodes = nodesOf(widget);
      const texts = nodes.filter(node => node.type === 'text');
      assert(!widget.children.some(node => node.type === 'spacer'), 'remaining height must go to content instead of a blank footer spacer');
      assert(widget.children.some(node => node.type === 'stack' && node.flex > 0), 'account content must receive the available height');
      const accountName = texts.find(node => node.text === '账号 1');
      assert(accountName.font.size >= (family === 'systemLarge' ? 15 : 13), 'account names stay readable at every size');
      for (const node of texts) {
        assert((node.text.match(/\d+\.\d+\.\d+\.\d+\/24/g) || []).length <= 1, 'each whitelist address must have its own row');
      }
      if (family === 'systemLarge') {
        const cells = widgetSlotCells(widget);
        assert.equal(cells.length + widgetHiddenRecords(widget), whitelist.length * count, 'every record is shown or counted');
        assert(cells.every(cell => cell.detail && cell.detail !== '空闲'), 'occupied slots show their whitelist networks');
      }
      assert.equal(calls.post.length, 0, 'layout changes must not alter a covered account');
    }
  }
  const unknownSlot = createContext({ widgetFamily: 'systemLarge',
    httpGet: () => response(officialPayload({ whitelist: [{ ip: '203.0.113.10/24' }] })),
  });
  const unknownWidget = visibleText(await runEgernReport(unknownSlot.ctx));
  assert.doesNotMatch(unknownWidget, /未占用/, 'an unknown slot must not make all numbered slots appear empty');
}

async function testWhitelistSortsNumberedSlotsBeforeAutomatic() {
  const whitelist = [
    { slot: 3, ip: '203.0.113.10/24' },
    { slot: null, ip: '192.0.2.20/24' },
    { slot: 1, ip: '198.51.100.30/24' },
    { slot: 0, ip: '192.0.2.40/24' },
    { slot: null, ip: '192.0.2.50/24' },
  ];
  const expected = ['#1 · 192.0.2.40', '#2 · 198.51.100.30', '#4 · 203.0.113.10', '自动 · 192.0.2.20', '自动 · 192.0.2.50'];
  for (const [trigger, widgetFamily, count, visible] of [
    ['PO0 防火墙上报状态', 'systemLarge', 1, expected],
    ['PO0 防火墙上报状态', 'systemLarge', 3, [expected[2]]],
    ['PO0 防火墙上报状态', 'systemMedium', 1, [expected[0], expected[2]]],
    ['查询官方白名单', '', 1, expected],
  ]) {
    const { ctx, calls, storage } = createContext({ trigger, widgetFamily,
      env: { PO0_FIREWALL_TOKENS: Array.from({ length: count }, (_, index) => `pgnfw_sort_${index}_not_real@0`).join(';') },
      httpGet: () => response(officialPayload({ whitelist })),
    });
    const widget = await runEgernReport(ctx);
    const rows = widgetWhitelistRows(widget);
    assert.deepEqual(rows.map(row => row.text), Array.from({ length: count }, () => visible).flat(), 'numbered records first, automatic last; the current record is never cut');
    const covered = rows.find(row => row.text === expected[2]);
    if (covered) assert(covered.highlighted, 'covered network stays green in widgets and read-only results without changing order');
    assert.equal(rows.filter(row => row.highlighted).length, covered ? count : 0);
    const saved = await officialStateOf(storage);
    assert.deepEqual(saved.entries[0].whitelist, whitelist, 'display sorting must not reorder stored API data');
    assert.equal(calls.post.length, 0);
  }
}

async function testWhitelistNetworkHighlightAcrossViews() {
  const nodesOf = node => [node, ...(node.children || []).flatMap(nodesOf)];
  for (const slot of [undefined, null, 0, 3]) {
    for (const trigger of ['PO0 官方防火墙上报状态', '查询官方白名单']) {
      const whitelist = [
        { ip: '192.0.2.10/24', slot: 4 },
        { ip: '203.0.113.0/24', ...(slot === undefined ? {} : { slot }) },
      ];
      const run = createContext({ trigger, widgetFamily: trigger.includes('上报状态') ? 'systemLarge' : '',
        env: { PO0_FIREWALL_TOKENS: 'pgnfw_highlight_not_real@0' },
        httpGet: () => response(officialPayload({ currentIp: '203.0.113.99/24', whitelist })),
      });
      const assertRows = widget => {
        const rows = widgetWhitelistRows(widget);
        const currentRow = rows.find(row => row.text.endsWith('203.0.113.0'));
        assert(currentRow.highlighted, 'same /24 must be green even without a slot or with a different host octet');
        assert.equal(currentRow.text, `${slot == null ? '自动' : '#' + (slot + 1)} · 203.0.113.0`);
        assert.doesNotMatch(visibleText(widget), /未编号|槽位未知/);
        assert(rows.filter(row => !row.text.endsWith('203.0.113.0')).every(row => !row.highlighted), 'other networks and empty slots must not be green');
      };
      assertRows(await runEgernReport(run.ctx));
      const saved = await officialStateOf(run.storage);
      assert.equal(saved.entries[0].currentInWhitelist, true);
      assert.equal(saved.entries[0].coveredSlot, slot ?? null, 'display labels must not invent a numbered slot');
      assert.equal(run.calls.post.length, 0, 'highlighting must not claim a slot');
      assert.equal(Boolean(saved.entries[0].lastAttemptAt), trigger.includes('上报状态'), 'read-only query must not advance report due time');
      run.ctx.name = run.ctx.trigger = '查看官方防火墙最近结果';
      run.ctx.widgetFamily = 'systemLarge';
      const recent = await runEgernReport(run.ctx);
      assertRows(recent);
      assert.match(visibleText(recent), /显示上次结果 · 本次未检查/, 'recent-result display must identify cached data');
      assert.equal(run.calls.get.length, 1, 'cached results must render without another request');
    }
  }
  const missing = createContext({ trigger: '查询官方白名单',
    httpGet: () => response(officialPayload({ whitelist: [{ ip: '192.0.2.10/24', slot: 0 }] })),
  });
  const missingRows = widgetWhitelistRows(await runEgernReport(missing.ctx));
  assert.equal(missingRows.length, 1);
  assert(missingRows.every(row => !row.highlighted), 'uncovered current IP must not highlight another network');
  assert.equal(missing.calls.post.length, 0);
}

async function testPublishedOfficialActionNamesAndLegacyAliases() {
  const expected = new Map([
    ['PO0 防火墙 · 查看配置', [0, 0]],
    ['PO0 防火墙状态', [1, 1]],
    ['PO0 防火墙 · 保存配置', [0, 0]],
    ['PO0 防火墙 · 启用自动上报', [0, 0]],
    ['PO0 防火墙 · 停用自动上报', [0, 0]],
    ['PO0 防火墙 · 强制上报', [1, 1]],
    ['PO0 防火墙 · 查询白名单', [1, 0]],
    ['PO0 防火墙 · 清除配置', [0, 0]],
    ['PO0 防火墙 · 最近结果', [0, 0]],
    ['PO0 防火墙 · 立即上报', [1, 1]],
    ['PO0 防火墙 · 定时上报', [1, 1]],
    ['PO0 防火墙 · 网络变化上报', [1, 1]],
  ]);
  const published = [...yamlSource.matchAll(/  - (generic|schedule|network):\n      name: (.+)/g)];
  assert.deepEqual(published.map(match => match[2]), [...expected.keys()]);
  const legacy = [
    ['查看本机配置', [0, 0]], ['查看最近结果', [0, 0]],
    ['PO0 防火墙上报状态', [1, 1]], ['立即上报', [1, 1]],
    ['仅官方防火墙立即上报', [1, 1]], ['仅官方防火墙强制上报', [1, 1]],
  ];
  for (const [name, counts, type] of [...published.map(match => [match[2], expected.get(match[2]), match[1]]), ...legacy]) {
    const run = createContext({ trigger: '' });
    run.ctx.script = { name, type: type || 'generic' };
    const result = await runEgernReport(run.ctx);
    assert.deepEqual([run.calls.get.length, run.calls.post.length], counts, name + ' must retain its intended action');
    if (name.includes('上报状态') || name === 'PO0 防火墙状态') {
      assert.match(visibleText(result), /已放行/);
      assert.doesNotMatch(visibleText(result), /仅查询/, 'renamed dashboard must not become a read-only query');
    }
  }
}

async function testSsidGuardAcrossReportEntrypoints() {
  const scenarios = [
    { script: { name: 'PO0 官方防火墙定时上报（后台自动）' }, cron: '* * * * *' },
    { script: { name: 'PO0 官方防火墙网络变化上报（后台自动）' } },
    { script: { name: '官方防火墙 · 立即上报' } },
    { script: { name: 'PO0 官方防火墙上报状态' } },
    { script: { name: 'PO0 官方防火墙上报状态' }, widgetFamily: 'systemLarge' },
    { script: { name: 'PO0 防火墙定时上报（后台自动）' }, cron: '* * * * *' },
    { script: { name: 'PO0 防火墙网络变化上报（后台自动）' } },
    { script: { name: '立即上报' } },
    { script: { name: '仅官方防火墙立即上报' } },
    { name: '立即上报' }, { trigger: '立即上报' },
    { script: { name: 'PO0 防火墙上报状态' } },
    ...['systemSmall', 'systemMedium', 'systemLarge'].map(widgetFamily => ({ script: { name: 'PO0 防火墙上报状态' }, widgetFamily })),
    { trigger: 'schedule', widgetFamily: 'systemMedium' },
    { script: { name: '仅官方防火墙强制上报' }, widgetFamily: 'systemMedium' },
  ];
  for (const scenario of [...scenarios].reverse()) {
    const setup = createContext({ trigger: 'force' });
    await runEgernReport(setup.ctx);
    const before = await setup.storage.get(OFFICIAL_STORAGE_KEY);
    const run = createContext({ storage: setup.storage, trigger: '', ssid: 'HomeWiFi', env: { SKIP_WIFI_SSIDS: 'Office;HomeWiFi' } });
    delete run.ctx.name; delete run.ctx.trigger;
    Object.assign(run.ctx, scenario);
    await runEgernReport(run.ctx);
    assert.equal(run.calls.get.length, 0, JSON.stringify(scenario) + ' must not GET on skipped SSID');
    assert.equal(run.calls.post.length, 0, JSON.stringify(scenario) + ' must not add a whitelist entry');
    assert.equal(await setup.storage.get(OFFICIAL_STORAGE_KEY), before, 'skip must preserve results and due timestamps');
    const saved = await stateOf(setup.storage);
    assert.equal(saved.skipType, 'wifi-ssid');
    assert.match(saved.uiNotice, /Wi-Fi 已跳过.*本次未上报/);
    assert.equal(run.calls.notifications.length, 0);
    // The next non-matching network can report immediately; skipped runs consume no interval.
    run.ctx.device.wifi.ssid = 'CafeWiFi';
    delete run.ctx.cron;
    run.ctx.script = { name: '立即上报' };
    await runEgernReport(run.ctx);
    assert.equal(run.calls.get.length, 1);
    assert.equal(run.calls.post.length, 1);
    assert.equal((await stateOf(setup.storage)).skipType, undefined);
  }
  // Current module settings must win over an earlier saved value without another save.
  const firstRun = createContext({ trigger: '', ssid: 'HomeWiFi', env: { SKIP_WIFI_SSIDS: 'HomeWiFi' }, widgetFamily: 'systemSmall' });
  const widget = await runEgernReport(firstRun.ctx);
  assert.equal(firstRun.calls.get.length + firstRun.calls.post.length, 0);
  assert.match(visibleText(widget), /Wi-Fi 已跳过/);
  assert.equal(await firstRun.storage.get(OFFICIAL_STORAGE_KEY), null);
  firstRun.ctx.env.SKIP_WIFI_SSIDS = '';
  await runEgernReport(firstRun.ctx);
  assert.equal(firstRun.calls.post.length, 1, 'clearing the live skip list takes effect immediately');
}

async function testSsidExplicitForceReadonlyAndUnavailable() {
  for (const trigger of ['PO0 防火墙 · 强制上报', '官方防火墙 · 强制上报', '仅官方防火墙强制上报', 'force', '查询官方白名单']) {
    const run = createContext({ trigger: '', ssid: 'HomeWiFi', env: { SKIP_WIFI_SSIDS: 'HomeWiFi' } });
    run.ctx.script = { name: trigger };
    await runEgernReport(run.ctx);
    assert.equal(run.calls.get.length, 1);
    assert.equal(run.calls.post.length, trigger === '查询官方白名单' ? 0 : 1);
  }
  for (const ssid of ['', null, 'homewifi', 'HomeWiFi-guest']) {
    const run = createContext({ trigger: '', widgetFamily: 'systemMedium', env: { SKIP_WIFI_SSIDS: 'HomeWiFi' } });
    run.ctx.script = { name: 'PO0 防火墙上报状态' };
    run.ctx.device.wifi.ssid = ssid;
    await runEgernReport(run.ctx);
    assert.equal(run.calls.post.length, 1, 'unavailable or nonmatching SSID follows the normal report path');
  }
}


async function testUiTimeUnitsSpacingAndUserNames() {
  const { formatDurationSeconds, formatTime } = await import('data:text/javascript;base64,' + Buffer.from(source + '\nexport { formatDurationSeconds, formatTime };').toString('base64'));
  for (const [input, expected] of [[30, '30 秒'], [60, '1 分钟'], [90, '1 分钟 30 秒'], [600, '10 分钟'], [3600, '1 小时'], [3661, '1 小时 1 分钟 1 秒'], [86400, '1 天']]) {
    assert.equal(formatDurationSeconds(input), expected);
  }
  assert.equal(formatDurationSeconds(0), '未知');
  globalThis.__PO0_EGERN_TEST_NOW = new Date(2026, 8, 29, 12, 0).getTime();
  assert.equal(formatTime(new Date(2026, 8, 29, 9, 5).toISOString()), '09:05');
  assert.equal(formatTime(new Date(2026, 8, 28, 9, 5).toISOString()), '09/28 09:05');
  assert.equal(formatTime(new Date(2025, 8, 28, 9, 5).toISOString()), '2025/09/28 09:05');
  assert.equal(formatTime('invalid'), '时间未知');
  assert.equal(formatTime(''), '未检查');
  const nodesOf = node => [node, ...(node.children || []).flatMap(nodesOf)];
  for (const family of ['systemSmall', 'systemMedium', 'systemLarge']) {
    for (const [seconds, expected] of [[90, '1 分钟 30 秒'], [600, '10 分钟'], [3661, '1 小时 1 分钟 1 秒']]) {
      const run = createContext({ trigger: 'PO0 防火墙状态', widgetFamily: family,
        env: { OFFICIAL_INTERVAL_SECONDS: String(seconds) },
        httpGet: () => response(officialPayload({ whitelist: [{ ip: '203.0.113.0/24' }] })),
      });
      const texts = nodesOf(await runEgernReport(run.ctx)).filter(node => node.type === 'text').map(node => node.text);
      assert(texts.includes('每 ' + expected));
      if (family !== 'systemSmall') assert(texts.includes('自动'), 'unnumbered records keep the familiar automatic label');
      for (const text of texts) {
        assert.doesNotMatch(text, /[\p{Script=Han}][A-Za-z0-9#]|[A-Za-z0-9][\p{Script=Han}]|\d+[smh]\b| {2,}|never|已加白|SSID跳过/u);
      }
      assert.equal(run.calls.post.length, 0);
    }
  }
  const named = createContext({ trigger: 'PO0 防火墙状态', widgetFamily: 'systemLarge', ssid: 'Home  5G',
    env: { PO0_FIREWALL_TOKENS: 'pgnfw_ui_name@0|手机  1' },
    httpGet: () => response(officialPayload({ whitelist: [{ ip: '203.0.113.0/24', slot: 0 }] })),
  });
  const text = visibleText(await runEgernReport(named.ctx));
  assert(text.includes('手机  1'));
  assert(text.includes('Home  5G'));
  const settings = createContext({ trigger: 'PO0 防火墙 · 查看配置', env: { OFFICIAL_INTERVAL_SECONDS: '90' } });
  assert(visibleText(await runEgernReport(settings.ctx)).includes('定期上报：每 1 分钟 30 秒'));
  assert.equal(settings.calls.get.length + settings.calls.post.length, 0);
}

async function testNotificationsUseAssignedSlotAndHonestLabels() {
  const updated = createContext({ trigger: 'PO0 防火墙 · 立即上报',
    httpPost: () => response(officialPayload({ whitelist: [{ ip: '203.0.113.0/24', slot: 3 }] })),
  });
  await runEgernReport(updated.ctx);
  assert.equal(updated.calls.notifications.length, 1);
  assert.match(JSON.stringify(updated.calls.notifications), /槽位 #4/);
  assert.doesNotMatch(JSON.stringify(updated.calls.notifications), /官方|Config|账号 #/);
  for (const [trigger, enabled, expected] of [['PO0 防火墙 · 立即上报', 'false', 0], ['PO0 防火墙 · 立即上报', 'true', 1], ['schedule', 'true', 0]]) {
    const run = createContext({ trigger, env: { NOTIFY_SUCCESS: enabled },
      httpGet: () => response(officialPayload({ whitelist: [{ ip: '203.0.113.0/24', slot: 0 }] })),
    });
    await runEgernReport(run.ctx);
    assert.equal(run.calls.notifications.length, expected);
  }
  const invalidIp = createContext({ trigger: 'PO0 防火墙 · 查询白名单',
    httpGet: () => response(officialPayload({ whitelist: [{ ip: 'invalid', slot: 0 }] })),
  });
  assert.match(visibleText(await runEgernReport(invalidIp.ctx)), /白名单 IP 无效/);
  assert.equal(invalidIp.calls.post.length, 0);
  const empty = createContext({ trigger: 'PO0 防火墙状态', widgetFamily: 'systemSmall', env: { PO0_FIREWALL_TOKENS: '' } });
  assert.doesNotMatch(visibleText(await runEgernReport(empty.ctx)), /0\/0/);
}


async function testExpandedOfficialSlots() {
 const token = 'pgnfw_expanded_fixture';
 for (const limit of [1, 5, 6, 7, 8, 9, 10]) {
  const slot = limit - 1;
  const payload = officialPayload({limit, whitelist:[{ip:'203.0.113.0/24',slot}]});
  const storage = createStorage();
  const save = createContext({storage,trigger:'保存本机 PO0 官方防火墙配置',env:{PO0_FIREWALL_TOKENS:token+'@'+slot}});
  await runEgernReport(save.ctx);
  assert.equal(save.calls.get.length,0);
  const hit = createContext({storage,env:{PO0_FIREWALL_TOKENS:token+'@0'},httpGet:()=>response(payload)});
  assert.equal((await runEgernReport(hit.ctx)).ok,true);
  assert.equal(hit.calls.post.length,0);
  assert.equal((await stateOf(storage)).official.entries[0].fixedSlot,slot,'saved expanded slot survives sync');
  const update = createContext({env:{PO0_FIREWALL_TOKENS:token+'@'+slot},httpGet:()=>response(officialPayload({limit})),httpPost:()=>response(payload)});
  assert.equal((await runEgernReport(update.ctx)).ok,true);
  assert.equal(update.calls.get.length,1);
  assert.equal(update.calls.post.length,1);
  assert(update.calls.post[0].url.endsWith('?slot='+slot));
  const readonly=createContext({trigger:'查询官方白名单',env:{PO0_FIREWALL_TOKENS:token+'@'+slot},httpGet:()=>response(officialPayload({limit}))});
  await runEgernReport(readonly.ctx);
  assert.equal((await officialStateOf(readonly.storage)).entries[0].status,'missing');
  assert.equal(readonly.calls.post.length,0);
 }
 for(const [limit,slot] of [[5,5],[6,9]]) {
  const run=createContext({env:{PO0_FIREWALL_TOKENS:token+'@'+slot},httpGet:()=>response(officialPayload({limit}))});
  const result=await runEgernReport(run.ctx);
  assert.equal(result.ok,false);
  assert.equal(run.calls.post.length,0);
  assert.match(visibleText(result),/指定槽位超出账号额度/);
  assert(!JSON.stringify([run.calls.logs,run.calls.notifications]).includes(token));
 }
 const {officialNormalizePayload}=await import('data:text/javascript;base64,'+Buffer.from(source+'\nexport {officialNormalizePayload};').toString('base64'));
 for(const limit of [0,11,5.5,'6',null,undefined]) assert.throws(()=>officialNormalizePayload({...officialPayload(),limit}));
 for(const slot of [6,10,-1,0.5,'5',true]) assert.throws(()=>officialNormalizePayload(officialPayload({limit:6,whitelist:[{ip:'203.0.113.0/24',slot}]})));
 assert.throws(()=>officialNormalizePayload(officialPayload({limit:1,whitelist:[{ip:'203.0.113.0/24'},{ip:'198.51.100.0/24'}]})));
 for(const limit of [6,10]) assert.equal(officialNormalizePayload(officialPayload({limit,whitelist:Array.from({length:limit},(_,slot)=>({ip:'192.0.2.'+slot+'/24',slot}))})).used,limit);
 const full=Array.from({length:10},(_,slot)=>({slot,ip:'192.0.2.'+slot+'/24'}));
 const widget=createContext({trigger:'PO0 防火墙状态',widgetFamily:'systemLarge',httpGet:()=>response(officialPayload({currentIp:'192.0.2.99/24',limit:10,whitelist:full}))});
 const result=await runEgernReport(widget.ctx);
 assert.match(visibleText(result),/占用 10\/10/);
 const fullCells=widgetSlotCells(result);
 assert.deepEqual(fullCells.map(cell=>Number(cell.label)),widgetSlotListOrder(10),'a full ten-slot list keeps every record');
 assert(fullCells.every(cell=>cell.state==='current'),'every record in the current /24 is highlighted; none is shown as free');
 assert(!visibleText(result).includes('未占用'));
 const query=createContext({trigger:'查询官方白名单',httpGet:()=>response(officialPayload({limit:10,whitelist:[...full].reverse()}))});
 assert.match(visibleText(await runEgernReport(query.ctx)),/#10 · 192\.0\.2\.9/);
}


const { WIDGET_COLORS: widgetPalette } = await import('data:text/javascript;base64,' + Buffer.from(source + '\nexport { WIDGET_COLORS };').toString('base64'));
// Large: the smallest current large widget (iPhone SE 2/3, 321x324). Medium keeps the stricter 141.
const LARGE_HEIGHT_BUDGET = 324;
const MEDIUM_HEIGHT_BUDGET = 141;

function sameColor(left, right) { return JSON.stringify(left) === JSON.stringify(right); }
function widgetNodes(node) { return [node, ...(node.children || []).flatMap(widgetNodes)]; }
// Grouped account cards: large views with two or three accounts and every medium account.
function widgetCards(widget) { return widgetNodes(widget).filter(node => node.type === 'stack' && sameColor(node.backgroundColor, widgetPalette.card)); }
// Slot cells keep shape cues besides color: solid current network, filled occupied, outlined free.
function widgetSlotCells(widget) {
  return widgetNodes(widget)
    .filter(node => node.type === 'stack' && (sameColor(node.borderColor, widgetPalette.slotLine)
      || ['greenFill', 'slot', 'slotOnCard'].some(key => sameColor(node.backgroundColor, widgetPalette[key]))))
    .map(node => {
      const box = widgetNodes(node).find(child => child !== node && child.type === 'stack' && child.width);
      const labelNode = box && widgetNodes(box).find(child => child.type === 'text');
      const detailNode = widgetNodes(node).find(child => child.type === 'text' && child !== labelNode);
      return {
        node, label: box ? labelNode?.text || '' : undefined, labelNode, detail: detailNode?.text,
        state: sameColor(node.backgroundColor, widgetPalette.greenFill) ? 'current' : node.borderColor ? 'empty' : 'used',
      };
    });
}
function widgetHiddenRecords(widget) {
  return widgetNodes(widget).filter(node => node.type === 'text' && /^另 \d+ 条$/.test(node.text)).reduce((sum, node) => sum + Number(node.text.match(/\d+/)[0]), 0);
}
// Whitelist records as read: the one-account slot list or the read-only query rows.
function widgetWhitelistRows(widget) {
  const rows = [];
  for (const node of widgetNodes(widget)) {
    if (node.type === 'text' && /^(?:#\d+|自动) · \d+\.\d+\.\d+\.\d+/.test(node.text)) {
      rows.push({ text: node.text.replace(/\/24$/, ''), highlighted: sameColor(node.textColor, widgetPalette.green) });
      continue;
    }
    const [box, address] = node.type === 'stack' && node.direction === 'row' ? node.children || [] : [];
    if (!(box?.type === 'stack' && box.width && address?.type === 'text' && /^\d+\.\d+\.\d+\.\d+$/.test(address.text))) continue;
    const label = widgetNodes(box).find(child => child.type === 'text')?.text;
    rows.push({ text: (/^\d+$/.test(label) ? '#' + label : label) + ' · ' + address.text,
      highlighted: sameColor(address.textColor, widgetPalette.green) || sameColor(address.textColor, widgetPalette.onGreen) });
  }
  return rows;
}
// The one-account list reads #1-#5 down the first column and #6-#10 down the second.
function widgetSlotListOrder(limit) {
  const order = [];
  for (let line = 0; line < Math.min(5, limit); line++) for (let column = 0; column * 5 + line < limit; column++) order.push(column * 5 + line + 1);
  return order;
}
// Conservative intrinsic budget: capped wrapping counts, font line height, fixed heights and padding.
// This catches content exceeding the smallest current widget, not native iOS pixel geometry.
function widgetHeightBudget(node) {
  const padding = Array.isArray(node.padding) ? node.padding[0] + node.padding[node.padding.length === 2 ? 0 : 2] : (node.padding || 0) * 2;
  if (node.type === 'text') return Number(node.font.size) * 1.2 * (node.maxLines || 1);
  if (node.type === 'image') return node.height || 0;
  if (node.type === 'spacer') return node.length || 0;
  const children = node.children || [];
  const sizes = children.map(widgetHeightBudget);
  const content = node.direction === 'row' ? Math.max(0, ...sizes) : sizes.reduce((sum, height) => sum + height, 0) + Math.max(0, sizes.length - 1) * (node.gap || 0);
  return Math.max(node.height || 0, padding + content);
}

async function testQuotaGridAcrossAccountCounts() {
  const {widgetFromState} = await import('data:text/javascript;base64,' + Buffer.from(source + '\nexport {widgetFromState};').toString('base64'));
  for (const count of [1, 2, 3]) for (const limit of [5, 6, 7, 10]) {
    const env = {PO0_FIREWALL_TOKENS: Array.from({length:count},(_,i)=>'pgnfw_grid_'+i+'_fixture@0').join(';')};
    const occupied = [0, limit - 2, limit - 1];
    const whitelist = occupied.map(slot => ({slot,ip:slot === limit - 1 ? '203.0.113.0/24' : '198.51.100.'+(slot+1)+'/24'}));
    const run = createContext({widgetFamily:'systemLarge',env,httpGet:()=>response(officialPayload({limit,currentIp:'203.0.113.254/24',whitelist})),httpPost:()=>{throw Error('Grid layout must not cause POST');}});
    const widget = await runEgernReport(run.ctx);
    const cells = widgetSlotCells(widget);
    assert.equal(cells.filter(cell=>cell.state==='current' && cell.label===String(limit)).length,count,'a last-slot hit stays visible');
    assert(cells.every(cell=>cell.labelNode.font.size>=10),'slot labels remain readable');
    if (count === 1) {
      assert.deepEqual(cells.map(cell=>Number(cell.label)),widgetSlotListOrder(limit),'map ordering is numeric and does not move hits first');
      assert.equal(cells.filter(cell=>cell.state==='used').length,2);
      assert.equal(cells.filter(cell=>cell.state==='empty').length,limit-3);
      assert.deepEqual(cells.filter(cell=>cell.state!=='empty').map(cell=>cell.detail).sort(),whitelist.map(row=>row.ip.replace('/24','')).sort(),'the one-account list shows every occupied network');
    } else {
      assert(cells.every(cell=>cell.state!=='empty'),'multi-account cards list records, not free positions');
      assert.equal(cells.length+widgetHiddenRecords(widget),count*whitelist.length,'every record is shown or counted');
      if (count === 2) assert.deepEqual(cells.map(cell=>Number(cell.label)),[1,limit-1,limit,1,limit-1,limit],'two accounts list every record in slot order');
    }
    assert(widgetHeightBudget(widget)<=LARGE_HEIGHT_BUDGET,'large content must fit the smallest large widget');
    assert.equal(widgetCards(widget).length,count === 1 ? 0 : count,'one account uses the full width; two or three use one card each');
    assert.match(visibleText(widget),new RegExp('共用 #'+limit));
    assert.equal(run.calls.get.length,count); assert.equal(run.calls.post.length,0);
    const before = (await officialStateOf(run.storage)).entries.map(entry=>entry.lastAttemptAt);
    const readonly = createContext({storage:run.storage,trigger:'查询官方白名单',env,httpGet:()=>response(officialPayload({limit,currentIp:'203.0.113.254/24',whitelist})),httpPost:()=>{throw Error('Read-only query cannot POST');}});
    const query = await runEgernReport(readonly.ctx);
    assert.equal(widgetNodes(query).filter(node=>node.type==='text' && /^(?:#\d+|自动) · /.test(node.text)).length,count*whitelist.length,'full read-only query keeps all occupied records');
    assert.deepEqual((await officialStateOf(run.storage)).entries.map(entry=>entry.lastAttemptAt),before);
    assert.equal(readonly.calls.post.length,0);
    const cached = await stateOf(run.storage);
    const missing = structuredClone(cached);
    missing.official.entries[0].status='missing'; missing.official.entries[0].currentInWhitelist=false;
    missing.official.entries[0].coveredSlot=null; missing.official.entries[0].whitelist=[]; missing.official.entries[0].used=0;
    const mixed = widgetFromState(missing,{widgetFamily:'systemLarge',env},'',env);
    const summary = widgetNodes(mixed).find(node=>node.type==='text' && (count === 1 ? node.text==='未放行' : /^\d+\/\d+ 已放行$/.test(node.text)));
    assert(sameColor(summary.textColor,widgetPalette.orange),'partial or missing coverage cannot use an all-success summary');
    assert.equal(widgetSlotCells(mixed).filter(cell=>cell.state==='current').length,count-1,'an uncovered account has no green slot');
  }
  const env={PO0_FIREWALL_TOKENS:'pgnfw_grid_degraded_fixture@0',PO0_FIREWALL_NAMES:'一个很长的账户显示名称 · 移动网络与办公室备用'};
  const run=createContext({widgetFamily:'systemLarge',env,httpGet:()=>response(officialPayload({limit:10,currentIp:'203.0.113.254/24',whitelist:[{slot:7,ip:'203.0.113.0/24'}]}))});
  const hitEight=await runEgernReport(run.ctx);
  assert.match(visibleText(hitEight),/共用 #8/); assert(widgetSlotCells(hitEight).some(cell=>cell.label==='8' && cell.state==='current'));
  const cached=await stateOf(run.storage);
  for(const slot of [null,undefined,'']) {
    const state=structuredClone(cached); state.official.entries[0].whitelist=[{ip:'203.0.113.0/24',slot}]; state.official.entries[0].coveredSlot=null;
    const widget=widgetFromState(state,{widgetFamily:'systemLarge',env},'',env);
    const cells=widgetSlotCells(widget);
    assert(!cells.some(cell=>/^\d+$/.test(cell.label)),'unnumbered data cannot invent numbered positions');
    assert.deepEqual(cells.filter(cell=>cell.state!=='empty').map(cell=>[cell.label,cell.detail]),[['自动','203.0.113.0']],'the real record stays visible as automatic');
    assert.equal(cells.filter(cell=>cell.state==='empty' && cell.label==='').length,9,'remaining quota is shown without positions');
    assert.doesNotMatch(visibleText(widget),/位置未提供/);
  }
  const unknown=structuredClone(cached); unknown.official.entries[0].limit=0; unknown.official.entries[0].used=undefined;
  const unknownWidget=widgetFromState(unknown,{widgetFamily:'systemLarge',env},'',env);
  assert.match(visibleText(unknownWidget),/占用未知/); assert(widgetSlotCells(unknownWidget).every(cell=>cell.state!=='empty'),'unknown quota shows records but no free cells');
  const full=structuredClone(cached); full.official.entries[0].used=10; full.official.entries[0].status='hit';
  full.official.entries[0].whitelist=Array.from({length:10},(_,slot)=>({slot,ip:slot===9?'203.0.113.0/24':'198.51.100.'+(slot+1)+'/24'}));
  full.official.entries[0].coveredSlot=9;
  const fullWidget=widgetFromState(full,{widgetFamily:'systemLarge',env},'',env);
  assert.match(visibleText(fullWidget),/占用 10\/10/); assert.match(visibleText(fullWidget),/槽位 #10/);
  assert(widgetSlotCells(fullWidget).every(cell=>cell.state!=='empty'),'full does not imply failure or an empty slot');
  assert(sameColor(widgetNodes(fullWidget).find(node=>node.type==='text' && node.text==='已放行').textColor,widgetPalette.green));
}

async function testWidgetRootsKeepOpaqueBackground() {
  const opaque = color => [color?.light, color?.dark].every(value => /^#[0-9A-F]{6}$/i.test(value || ''));
  const roots = [];
  for (const widgetFamily of ['systemSmall', 'systemMedium', 'systemLarge']) {
    for (const env of [{}, { PO0_FIREWALL_TOKENS: '' }]) {
      roots.push(await runEgernReport(createContext({ widgetFamily, env, httpGet: () => response(officialPayload({ whitelist: [{ ip: '203.0.113.0/24', slot: 0 }] })) }).ctx));
    }
    roots.push(await runEgernReport(createContext({ widgetFamily, httpGet: () => response({}, 503) }).ctx));
  }
  roots.push(await runEgernReport(createContext({ trigger: '查询官方白名单', httpGet: () => response(officialPayload()) }).ctx));
  roots.push(await runEgernReport(createContext({ trigger: 'PO0 防火墙 · 清除配置' }).ctx));
  for (const root of roots) {
    assert.equal(root.type, 'widget');
    assert.deepEqual(root.backgroundColor, { light: '#F4F7FB', dark: '#262C37' }, 'mist blue-gray per appearance, distinct from black wallpapers in dark mode');
    assert(opaque(root.backgroundColor));
    assert.equal(root.backgroundGradient, undefined, 'solid background without a gradient');
    assert(!JSON.stringify(root).includes('rgba('), 'no translucent colors anywhere on the widget');
  }
}

async function testWidgetMixedNumberingListsRealRecords() {
  const lists = [
    [{ip:'124.221.169.0/24',slot:0},{ip:'203.0.113.0/24'},{ip:'115.192.8.0/24'}],
    [{ip:'124.221.169.0/24',slot:0},{ip:'218.108.36.0/24',slot:1},{ip:'39.170.12.0/24',slot:2},{ip:'122.224.5.0/24'},{ip:'203.0.113.0/24'},{ip:'39.182.40.0/24'}],
  ];
  const expected = [
    ['#1 · 124.221.169.0','自动 · 203.0.113.0','自动 · 115.192.8.0'],
    ['#1 · 124.221.169.0','#2 · 218.108.36.0','#3 · 39.170.12.0','自动 · 122.224.5.0','自动 · 203.0.113.0','自动 · 39.182.40.0'],
  ];
  for (const [family,count,visible] of [['systemLarge',1,[expected[0]]],['systemLarge',2,expected],['systemMedium',1,[expected[0]]]]) {
    const env={PO0_FIREWALL_TOKENS:Array.from({length:count},(_,i)=>'pgnfw_mixed_'+i+'_fixture').join(';')};
    const run=createContext({widgetFamily:family,env,httpGet:url=>response(officialPayload({limit:7,currentIp:'203.0.113.25/24',whitelist:lists[url.includes('_1_')?1:0]}))});
    const widget=await runEgernReport(run.ctx);
    const rows=widgetWhitelistRows(widget);
    assert.deepEqual(rows.map(row=>row.text),visible.flat(),'mixed numbering still lists every whitelisted network');
    assert.deepEqual(rows.filter(row=>row.highlighted).map(row=>row.text),Array.from({length:count},()=>'自动 · 203.0.113.0'),'the automatic current record is green');
    assert.doesNotMatch(visibleText(widget),/位置未提供|自动槽位/);
    assert.match(visibleText(widget),/占用 3\/7/);
    if (family==='systemLarge' && count===1) assert.equal(widgetSlotCells(widget).filter(cell=>cell.state==='empty' && cell.label==='').length,4,'free quota stays visible without numbers');
    assert(widgetHeightBudget(widget)<=(family==='systemLarge'?LARGE_HEIGHT_BUDGET:MEDIUM_HEIGHT_BUDGET));
    assert.equal(run.calls.post.length,0);
  }
}

async function testWidgetErrorsHiddenAccountsAndBounds() {
  const {widgetFromState} = await import('data:text/javascript;base64,' + Buffer.from(source + '\nexport {widgetFromState};').toString('base64'));
  const longError='服务暂时不可用，请稍后重试。'.repeat(20);
  for(const count of [1,2,3,4]) {
    const env={PO0_FIREWALL_TOKENS:Array.from({length:count},(_,i)=>'pgnfw_bounds_'+i+'_fixture@0').join(';'),PO0_FIREWALL_NAMES:Array.from({length:count},(_,i)=>'办公室与移动网络备用账户 '+(i+1)).join(';')};
    const run=createContext({widgetFamily:'systemLarge',env,httpGet:url=>response(officialPayload({limit:10,currentIp:url.includes('_0_')?'203.0.113.254/24':'192.0.2.254/24',whitelist:[{slot:9,ip:url.includes('_0_')?'203.0.113.0/24':'192.0.2.0/24'}]}))});
    const initial=await runEgernReport(run.ctx);
    assert(widgetHeightBudget(initial)<=LARGE_HEIGHT_BUDGET,'distinct long IPs stay inside the large budget');
    const state=await stateOf(run.storage);
    const last=count-1; state.official.entries[last].status='error';state.official.entries[last].error=longError;
    state.official.entries[last].limit=0;state.official.entries[last].used=undefined;
    state.skipped=true;
    for(const family of ['systemSmall','systemMedium','systemLarge']) {
      const widget=widgetFromState(state,{widgetFamily:family,env},'',env);
      const maximum=family==='systemSmall'?2:3;
      const names=widgetNodes(widget).filter(node=>node.type==='text' && node.text.startsWith('办公室'));
      assert.equal(names.length,Math.min(maximum,count),'each visible account appears exactly once');
      assert(names.every(node=>node.maxLines===1 && node.minScale>=0.85),'long names shrink slightly, then truncate on one line');
      assert.match(visibleText(widget),/1 个(?:账号)?异常/,'all accounts, including hidden ones, contribute errors');
      if(count>maximum) assert.match(visibleText(widget),new RegExp('另 ' + (count-maximum) + ' 个账号'),'hidden accounts remain explicit at every size');
      if(family==='systemMedium') {
        assert.equal(widgetCards(widget).length,Math.min(maximum,count));
        assert(widgetHeightBudget(widget)<=MEDIUM_HEIGHT_BUDGET,'medium content must fit the narrow height budget');
        const longTimer = widgetFromState({...state,skipped:false},{widgetFamily:family,env:{...env,OFFICIAL_INTERVAL_SECONDS:'3661'}},'',{...env,OFFICIAL_INTERVAL_SECONDS:'3661'});
        assert(widgetHeightBudget(longTimer)<=MEDIUM_HEIGHT_BUDGET,'a two-line long interval remains inside the medium budget');
        assert(visibleText(longTimer).includes('每 1 小时 1 分钟 1 秒') || count>maximum);
      }
      if(family==='systemLarge') {
        assert(widgetHeightBudget(widget)<=LARGE_HEIGHT_BUDGET,'long error wrapping is bounded');
        const visibleError=[widget,...widgetCards(widget)].reverse().find(node=>widgetNodes(node).some(child=>child.text===longError));
        if(count<=maximum) assert(visibleError,'the failing account explains its error');
        if(visibleError) { assert.equal(widgetSlotCells(visibleError).length,0,'error replaces details'); assert.match(visibleText(visibleError),/占用未知/); }
      }
    }
    assert.equal(run.calls.get.length,count);assert.equal(run.calls.post.length,0);
    assert.equal((await officialStateOf(run.storage)).entries.length,count,'display limit does not delete or reject accounts');
  }
}

async function testUnconfiguredWidgetsCenterTheSetupStep() {
  for (const [widgetFamily, budget] of [['systemSmall', 148], ['systemMedium', MEDIUM_HEIGHT_BUDGET], ['systemLarge', LARGE_HEIGHT_BUDGET]]) {
    const empty = createContext({ widgetFamily, env: { PO0_FIREWALL_TOKENS: '' } });
    const widget = await runEgernReport(empty.ctx);
    const text = visibleText(widget);
    assert.match(text, /尚未配置账号/);
    assert.match(text, /保存配置/);
    assert.doesNotMatch(text, /未检查|每 \d+ 分钟/, 'no placeholder status, schedule or time before an account exists');
    assert(widgetNodes(widget).some(node => node.src === 'sf-symbol:key.fill'));
    assert(widget.children.some(node => node.type === 'stack' && node.flex > 0), 'the setup step takes the remaining height');
    assert(widgetHeightBudget(widget) <= budget, 'the empty state fits the smallest widget of its size');
    assert.equal(empty.calls.get.length + empty.calls.post.length, 0);
  }
}

async function testMistPaletteRoles() {
  const colorOf = (widget, pattern) => widgetNodes(widget).find(node => node.type === 'text' && pattern.test(node.text))?.textColor;
  const env = { PO0_FIREWALL_TOKENS: 'pgnfw_mist_a_fixture@0|手机;pgnfw_mist_b_fixture@1|办公室;pgnfw_mist_c_fixture|家里' };
  const run = createContext({ widgetFamily: 'systemMedium', env,
    httpGet: url => url.includes('mist_c') ? response({}, 503) : response(officialPayload({ whitelist: [{ ip: '203.0.113.0/24', slot: 0 }] })) });
  const widget = await runEgernReport(run.ctx);
  assert(sameColor(colorOf(widget, /^203.0.113.10$/), widgetPalette.accent), 'the exit IP uses the theme accent');
  assert(![widgetPalette.green, widgetPalette.orange, widgetPalette.red].some(color => sameColor(color, widgetPalette.accent)), 'the accent never reads as a status');
  assert(!sameColor(widgetPalette.greenFill, widgetPalette.green), 'the current chip fill stays softer than the status green');
  const symbols = widgetNodes(widget).filter(node => node.type === 'image').map(node => node.src);
  assert(!symbols.includes('sf-symbol:checkmark.circle.fill'), 'allowed accounts use a quiet dot, not a repeated check symbol');
  assert(symbols.includes('sf-symbol:xmark.circle.fill'), 'a failed account keeps its symbol');
  const dots = widgetNodes(widget).filter(node => node.type === 'stack' && node.borderRadius && node.width === node.height && sameColor(node.backgroundColor, widgetPalette.green));
  assert.equal(dots.length, 2, 'each allowed account shows one green dot');
  assert.equal(run.calls.post.length, 0);
}

const tests = [
  testMistPaletteRoles,
  testUnconfiguredWidgetsCenterTheSetupStep,
  testQuotaGridAcrossAccountCounts,
  testWidgetMixedNumberingListsRealRecords,
  testWidgetRootsKeepOpaqueBackground,
  testWidgetErrorsHiddenAccountsAndBounds,
  testExpandedOfficialSlots,
  testUiTimeUnitsSpacingAndUserNames,
  testNotificationsUseAssignedSlotAndHonestLabels,
  testWhitelistNetworkHighlightAcrossViews,
  testPublishedOfficialActionNamesAndLegacyAliases,
  testSsidGuardAcrossReportEntrypoints,
  testSsidExplicitForceReadonlyAndUnavailable,
  testWhitelistSortsNumberedSlotsBeforeAutomatic,
  testWidgetUsesSpaceAndSeparatesWhitelistRows,
  testWidgetLatestCheckAndDifferentExits,
  testWidgetAccountDetailsAcrossSizes,
  testWidgetExpandedDetailsAndUnknownQuota,
  testOfficialNetworkTargets,
  testOfficialIntervalDefaultsAndLegacyAlias,
  testLegacyAccountTimesAndNewTarget,
  testInlineOfficialTargetsPersistAndMatchNames,
  testInlineOfficialTargetValidation,
  testPerAccountOfficialTimersAndReadonlyState,
  testNetworkChangesBypassOptionalTimer,
  testFlexibleOfficialSeparators,
  testSavedSlotSurvivesSyncedEnvironment,
  testHitUsesDirectGetOnlyAndStaysQuiet,
  testOfficialOnlyIgnoresSshSchemaDefaults,
  testMissingReportsWithFixedSlotAndNotifiesUpdate,
  testWidgetAndReportStatusInitializeSavedToken,
  testSharedNetworkDoesNotClaimAnotherSlot,
  testPost403RechecksOnceWithoutRepeatingWrite,
  testGet403DoesNotPostOrAssumeSlotConflict,
  testValidMissingStatusReturnsSuccessWithoutPost,
  testGetFailureNeverPostsAndDoesNotLeakToken,
  testHttpGetFailureNeverPosts,
  testAccountAndServiceLists,
  testTransportAndLimits,
  testUnexpectedErrorRedactsTokensAndBearer,
  testMalformedAndDuplicateTokensFailClosed,
  testDuplicateNumericResponseSlotIsRejectedWithoutPost,
  testMalformedOfficialPayloadFailsClosedWithoutPost,
  testSharedRunLockAcrossModesAndContexts,
  testEgernLockExpiryAndOwnerReplacement,
  testIndependentOfficialDueUsesLastAttemptAndManualBypassesDue,
  testSsidSkipsOfficialAndExistingSshTogether,
  testEgernTimeoutBudget,
  testEgernScriptCopiesStaySynchronized,
  testEgernWidgetBindingsStayCompatible,
  testWidgetIgnoresRetiredSettings,
];

for (const test of tests) {
  try {
    await test();
    console.log(`ok - ${test.name}`);
  } catch (error) {
    console.error(`FAIL - ${test.name}: ${error.message}`);
    process.exitCode = 1;
  } finally {
    delete globalThis.__PO0_EGERN_TEST_NOW;
  }
}

if (!process.exitCode) console.log('PASS: Egern official-only firewall mock checks passed.');
