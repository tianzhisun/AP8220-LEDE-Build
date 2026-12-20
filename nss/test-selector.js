// Exercise Lean's real selector with a memory-only UCI store.
const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const zones = fs.readFileSync('feeds/luci/applications/luci-app-firewall/htdocs/luci-static/resources/view/firewall/zones.js', 'utf8');
const selector = zones.split('"offloading_type"')[1];
assert.ok(selector, 'LuCI offloading selector missing');
const handlers = selector.match(/o\.load\s*=\s*function[\s\S]*?o\.write\s*=\s*function[\s\S]*?\n\s*};/);
assert.ok(handlers, 'Check upstream selector load/write functions');
const store = { firewall: {}, ecm: { acceleration_engine: 'auto' } };
const uci = {
  get: (pkg, section, key) => key ? store[pkg][key] : store[pkg],
  set: (pkg, section, key, val) => { store[pkg][key] = val; },
  unset: (pkg, section, key) => { delete store[pkg][key]; }
};
const o = {};
vm.runInNewContext(handlers[0], {
  o, uci, hasQualcommECM: true, hasMediatekHNAT: false,
  L: { hasSystemFeature: () => true }
});
assert.equal(o.load('defaults'), '4');
for (const value of ['0', '4', '1', '4', '2', '4']) {
  o.write('defaults', value);
  assert.equal(store.ecm.acceleration_engine, value === '4' ? 'auto' : 'disabled');
  assert.equal(store.firewall.flow_offloading, ['1', '2'].includes(value) ? '1' : '0');
  assert.equal(store.firewall.flow_offloading_hw === '1', value === '2');
  assert.equal(o.load('defaults'), value);
}
console.log('Verified LuCI None, software, hardware and NSS Auto transitions');

const delay = zones.split("s.option(form.Value, 'accel_delay_pkts'")[1];
assert.ok(delay && delay.includes("range(0,128)"));
const code = delay.match(/o\.load\s*=\s*function[\s\S]*?o\.write\s*=\s*function[\s\S]*?\n\s*};/);
assert.ok(code);
const field = {};
vm.runInNewContext(code[0], { o: field, uci });
assert.equal(field.load(), '24');
for (const value of ['0', '08', '24', '128']) {
  field.write('defaults', value);
  assert.equal(field.load(), String(Number(value)));
  assert.equal(store.firewall.accel_delay_pkts, undefined);
  assert.equal(store.ecm.acceleration_engine, 'auto');
}
console.log('Verified ECM delay default, zero and UCI namespace');
