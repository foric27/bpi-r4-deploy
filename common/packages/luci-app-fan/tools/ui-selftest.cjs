'use strict';
/*
 * Проверка логики страницы fan.js без браузера и LuCI.
 * Строки не переводятся: `_()` возвращает msgid, поэтому проверки английские.
 */
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.join(__dirname, '../htdocs/luci-static/resources/view/fan.js'), 'utf8');
const frames = new Map();
let id = 0, removed = 0;
const document = { hidden: false, documentElement: {}, body: {}, removeEventListener() {} };
const sandbox = {
 document, window: { removeEventListener() {} }, console,
 _: s => s, E() {}, form: {}, uci: {}, L: {},
 rpc: { declare: () => () => Promise.resolve({}) },
 view: { extend: value => value }, poll: { remove() { removed++; } },
 requestAnimationFrame(callback) { frames.set(++id, callback); return id; },
 cancelAnimationFrame(value) { frames.delete(value); }
};
const view = vm.runInNewContext('(function(){' + source + '\n})()', sandbox);
view.disposed = false;
view.root = { isConnected: true };
view.motion = { matches: false, removeEventListener() {} };
view.rate = 1;
view.animation = {
 state: 'paused', updates: 0,
 play() { this.state = 'running'; }, pause() { this.state = 'paused'; },
 updatePlaybackRate(rate) { this.rate = rate; this.updates++; }, cancel() { this.state = 'cancelled'; }
};
for (const key of ['device', 'note', 'cpu', 'pwm', 'rpm', 'mode', 'modeDetail'])
 view[key] = { textContent: '', setAttribute(key, value) { this[key] = value; } };
view.badge = { dataset: {}, lastChild: { textContent: '' } };
view.progress = Object.fromEntries(['cpu', 'pwm'].map(key => [key, {
 dataset: {}, firstChild: { style: {} },
 setAttribute(key, value) { this[key] = value; }, removeAttribute(key) { delete this[key]; }
}]));

const kernelStatus = {
 supported: true, pwm_supported: true, thermal_supported: true,
 mode: 'monitor', pwm_percent: 50, pwm_raw: '128', pwm_writable: true,
 tach_available: false, tach_rpm: '', zone_temp: 48.6, zone_max_trip: 120.0,
 thermal_policy: 'step_wise', cooling_state: 1, cooling_max: 3
};

view.updateStatus(kernelStatus);
assert.equal(view.badge.lastChild.textContent, 'Kernel control');
assert.equal(view.badge.dataset.state, 'running');
assert.equal(view.cpu.textContent, '48.6');
assert.equal(view.pwm.textContent, '50');
assert.equal(view.rpm.textContent, '—');
assert.match(view.rpm['aria-label'], /Speed unavailable/);
assert.equal(view.mode.textContent, 'Kernel control');
assert.equal(view.modeDetail.textContent, 'step_wise · 1/3');
assert.match(view.note.textContent, /No tachometer input/);
assert.equal(view.progress.cpu.firstChild.style.width, '40.5%');
assert.equal(view.progress.pwm.firstChild.style.width, '50%');
assert.equal(view.animation.state, 'running');

view.updateStatus({ ...kernelStatus, mode: 'manual', pwm_writable: false });
assert.equal(view.badge.lastChild.textContent, 'Manual');
assert.match(view.note.textContent, /requires write access/);
view.updateStatus({ ...kernelStatus, mode: 'manual', pwm_writable: true });
assert.match(view.note.textContent, /may conflict with the kernel thermal governor/);

view.updateStatus({ ...kernelStatus, tach_available: true, tach_rpm: '1800' });
assert.equal(view.rpm.textContent, '1800');
assert.match(view.rpm['aria-label'], /Measured speed/);

view.updateStatus({ ...kernelStatus, pwm_percent: 0 });
assert.equal(view.animation.state, 'paused');
assert.equal(view.progress.pwm.firstChild.style.width, '0%');

view.updateStatus({ ...kernelStatus, supported: false, pwm_supported: false, thermal_supported: false });
assert.equal(view.badge.lastChild.textContent, 'Unsupported device');
assert.equal(view.mode.textContent, '—');
assert.equal(view.modeDetail.textContent, '—');
assert.equal(view.animation.state, 'paused');

view.updateStatus({}, true);
assert.equal(view.badge.lastChild.textContent, 'Status unavailable');
assert.equal(view.cpu.textContent, '—');
assert.match(view.note.textContent, /Retrying automatically/);
assert.equal(view.progress.cpu.firstChild.style.width, '0%');

view.updateStatus(kernelStatus);
assert.equal(view.note.textContent, 'No tachometer input: RPM is not measured.');
assert.equal(view.animation.state, 'running');

view.poller = () => {}; const animation = view.animation; view.cleanup();
assert.equal(removed, 1);
assert.equal(animation.state, 'cancelled');
assert.equal(view.animation, null);
assert(view.disposed);

console.log('PASS fan monitor/manual states, tach fallback, failure recovery and cleanup');
