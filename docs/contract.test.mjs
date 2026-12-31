// The page's data rules against the cases shared with the app, tcat-api and ha-tcat: `node docs/contract.test.mjs`.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

process.env.TZ = 'Pacific/Auckland';   // the reader's time zone must not matter

const read = (name) => readFileSync(new URL(`../test/contract/${name}`, import.meta.url));
const html = readFileSync(new URL('index.html', import.meta.url), 'utf8');
const src = html.split('<script id="tcat">')[1].split('</script>')[0];
const TCAT = new Function(`${src}\nreturn TCAT;`)();

const gtfs = await TCAT.parseTimetable(new Uint8Array(read('gtfs.zip')));
const { departures } = JSON.parse(read('cases.json'));
for (const c of departures) {
  const live = c.tripUpdates ? TCAT.parseTripUpdates(new Uint8Array(read(c.tripUpdates))) : new Map();
  const direction = (d) => gtfs.trips.get(d.trip).dir || d.terminus;
  const got = gtfs.departures(c.stop, new Date(c.now), live, {
    count: c.limit ?? 20, hours: c.hours ?? 4, onlyRoutes: c.line ? new Set([c.line]) : null,
  }).filter((d) => !c.direction || direction(d) === c.direction);   // the page has no direction filter
  assert.deepEqual(
    got.map((d) => ({
      trip: d.trip, line: d.route.id, direction: direction(d), terminus: d.terminus,
      scheduled: d.scheduled, time: d.time, delay: d.delay,
    })),
    c.expected.map((e) => ({ ...e, scheduled: Date.parse(e.scheduled) / 1000, time: Date.parse(e.time) / 1000 })),
    c.name,
  );
}
console.log(`${departures.length} cas du contrat : ok`);
