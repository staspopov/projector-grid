const mobileMonitoringPage = r'''
<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Projector Control · Monitoring</title>
<style>
:root{color-scheme:dark;font:16px system-ui;background:#101217;color:#edf0f7}
body{max-width:680px;margin:auto;padding:20px} h1{font-size:1.55rem;margin:0}
header{margin-bottom:20px} #status{color:#bac5db}
details{background:#1b202b;border:1px solid #343e51;border-radius:12px;padding:14px;margin-bottom:10px}
summary{cursor:pointer;list-style:none} summary::-webkit-details-marker{display:none}
.title{display:flex;justify-content:space-between;align-items:center;gap:8px;margin-bottom:12px}
.title::after{content:'+';color:#bac5db} details[open] .title::after{content:'−'}
.title small{display:block;margin-top:3px;font-size:.8rem;font-variant-numeric:tabular-nums}
.indicators{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:6px}
.indicator{background:#111620;border-radius:8px;padding:7px;min-width:0}
.indicator small{display:block;margin-bottom:4px} small,dt{color:#bac5db}
.indicator b{font-size:.83rem;overflow-wrap:anywhere}
.good{color:#84e6ae}.warn{color:#ffd180}.bad{color:#ff9d9d}.muted{color:#bac5db}
dl{display:grid;grid-template-columns:1fr 2fr;gap:6px 12px;margin-bottom:0} dd{margin:0;overflow-wrap:anywhere}
</style>
<header><h1>Projector Monitoring</h1><p id="status" role="status">Connecting…</p></header>
<main id="cards"></main>
<script>
const status = document.querySelector('#status'), cards = document.querySelector('#cards');

function element(tag, value) { const e = document.createElement(tag); e.textContent = value; return e; }
function indicator(label, value, tone) {
  const box = element('span', '');
  box.className = 'indicator';
  const state = element('b', value);
  state.className = tone;
  box.append(element('small', label), state);
  return box;
}
function indicators(n) {
  const online = n.connectionStatus === 'connected' || n.connectionStatus === 'unprotected';
  const [connection, connectionTone] = ({
    connected: ['Online', 'good'], unprotected: ['Online', 'good'],
    offline: ['Offline', 'bad'], unauthorized: ['Auth error', 'bad'],
    reconnecting: ['Reconnecting', 'warn']
  })[n.connectionStatus] ?? ['Unknown', 'muted'];
  const [power, powerTone] = online ? ({
    on: ['On', 'good'], standby: ['Standby', 'muted'],
    warmingUp: ['Warming up', 'warn'], coolingDown: ['Cooling down', 'warn']
  })[n.powerStatus] ?? ['Unknown', 'muted'] : ['—', 'muted'];
  const raw = String(n.signal ?? '').trim().toUpperCase();
  const [signal, signalTone] = !online || n.powerStatus !== 'on' ? ['—', 'muted']
    : raw === 'NO SIGNAL' ? ['No signal', 'bad']
    : raw.startsWith('PARTIAL SIGNAL') ? ['Partial', 'warn']
    : !raw || raw === '-' || raw === '—' || raw.includes('UNKNOWN') || raw === 'N/A'
      ? ['Unknown', 'muted'] : ['Active', 'good'];
  const row = element('span', '');
  row.className = 'indicators';
  row.append(indicator('Link', connection, connectionTone),
    indicator('Power', power, powerTone), indicator('Signal', signal, signalTone));
  return row;
}
let lastSnapshot;
function render(nodes) {
  const snapshot = JSON.stringify(nodes);
  if (snapshot === lastSnapshot) return;
  lastSnapshot = snapshot;
  const open = new Set([...cards.querySelectorAll('details[open]')].map(e => e.dataset.id));
  cards.replaceChildren();
  for (const n of nodes) {
    const card = document.createElement('details');
    card.dataset.id = n.id;
    card.open = open.has(n.id);
    const summary = document.createElement('summary');
    const title = element('span', '');
    title.className = 'title';
    const identity = element('span', '');
    identity.append(element('strong', n.name), element('small', n.ipAddress));
    title.append(identity);
    summary.append(title, indicators(n));
    const info = document.createElement('dl');
    for (const [label, value] of Object.entries({
      Input: n.input, 'Video signal': n.signal, Shutter: n.shutterStatus,
      'Intake temperature': n.intakeTemp, 'Exhaust temperature': n.exhaustTemp, Errors: n.errors
    })) info.append(element('dt', label), element('dd', value));
    card.append(summary, info);
    cards.append(card);
  }
  if (!nodes.length) cards.append(element('p', 'No projectors in this project.'));
}
async function refresh() {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 4000);
  try {
    const response = await fetch('/monitoring', {
      cache: 'no-store', signal: controller.signal
    });
    if (!response.ok) throw Error();
    const nodes = await response.json();
    render(nodes);
    status.textContent = 'Connected · ' + nodes.length + ' projectors';
    status.className = 'good';
  } catch (_) {
    status.textContent = 'Connection lost. Retrying…';
    status.className = 'warn';
    cards.hidden = true;
  } finally { clearTimeout(timeout); }
  if (status.textContent.startsWith('Connected')) cards.hidden = false;
  setTimeout(refresh, 1500);
}
refresh();
</script>
''';
