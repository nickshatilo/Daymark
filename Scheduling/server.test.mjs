import test from 'node:test'
import assert from 'node:assert/strict'
import { once } from 'node:events'
import { randomUUID } from 'node:crypto'
import { schedulingService } from './server.mjs'

async function setup(t) {
  const owner = randomUUID()
  const server = schedulingService({ file: ':memory:', owner }).listen(0, '127.0.0.1')
  await once(server, 'listening')
  t.after(() => server.close())
  const url = 'http://127.0.0.1:' + server.address().port
  const request = (path, body, method = body ? 'POST' : 'GET') => fetch(url + path, {
    method,
    headers: {
      'Content-Type': 'application/json',
      ...(path.startsWith('/owner') ? { Authorization: 'Bearer ' + owner } : {})
    },
    body: body && JSON.stringify(body)
  })
  const start = Math.floor(Date.now() / 1000) + 3600
  const slots = [0, 3600].map(delta => ({ start: start + delta, end: start + delta + 1800 }))
  const publish = async kind => {
    const response = await request('/owner', { kind, title: 'Studio visit', slots })
    assert.equal(response.status, 201)
    return (await response.json()).id
  }
  return { request, publish, start, slots }
}

test('one reservation across overlapping pages and simultaneous submissions', async t => {
  const { request, publish, start } = await setup(t)
  const ids = await Promise.all([publish('booking'), publish('booking')])
  const attempts = await Promise.all(ids.map(id => request('/public/' + id, { name: 'Guest', choices: [start] })))
  assert.deepEqual(attempts.map(r => r.status).sort(), [200, 409])
  const pages = await (await request('/owner')).json()
  assert.equal(pages.filter(p => p.selected === start).length, 1)
  assert.equal(pages.flatMap(p => p.replies).length, 1)
})

test('guests can vote but their names and choices remain private', async t => {
  const { request, publish, slots, start } = await setup(t)
  const id = await publish('poll')
  const endpoint = '/public/' + id
  const response = await request(endpoint, { name: 'Guest', choices: slots.map(s => s.start) })
  assert.equal(response.status, 200)
  const publicView = await (await request(endpoint)).json()
  assert.equal(publicView.replies, undefined)
  assert.equal(publicView.selected, null)
  const poll = await (await request('/owner/' + id)).json()
  assert.equal(poll.replies[0].name, 'Guest')
  assert.equal(poll.replies[0].choices.length, 2)
  assert.equal((await request('/owner/' + id, { choices: [start] })).status, 200)
  assert.equal((await (await request(endpoint)).json()).selected, start)
  assert.equal((await request('/owner/' + id, undefined, 'DELETE')).status, 200)
  assert.equal((await request(endpoint)).status, 404)
})

test('a guest must choose an offered future time and supply a name', async t => {
  const { request, publish, start } = await setup(t)
  const id = await publish('booking')
  for (const [name, choices] of [['', [start]], ['Guest', [start + 1]], ['Guest', [start, start + 3600]]]) {
    assert.equal((await request('/public/' + id, { name, choices })).status, 400)
  }
  assert.equal((await request('/s/' + id)).status, 200)
  assert.equal((await request('/page.js')).status, 200)
})

test('confirmed links export UTC calendar files without guest data or the page key', async t => {
  const { request, slots, start } = await setup(t)
  const title = 'Visit, A; ' + '☕'.repeat(30)
  const { id } = await (await request('/owner', { kind: 'booking', title, slots })).json()
  const url = '/public/' + id
  assert.equal((await request(url + '/event.ics')).status, 404)
  await request(url, { name: 'Private guest', choices: [start] })
  const file = await request(url + '/event.ics')
  assert.match(file.headers.get('content-type'), /text\/calendar/)
  const text = await file.text()
  assert.ok(text.split('\r\n').every(line => Buffer.byteLength(line) <= 75))
  assert.ok(text.replaceAll('\r\n ', '').includes('SUMMARY:Visit\\, A\\; ' + '☕'.repeat(30)))
  assert.match(text, /DTSTART:\d{8}T\d{6}Z/)
  assert.ok(!text.includes('Private guest') && !text.includes(id))
  assert.deepEqual((await (await request(url)).json()).slots, [slots[0]])
})

test('cross-page reservations disappear from open polls and stale votes fail', async t => {
  const { request, publish, start, slots } = await setup(t)
  const booked = await publish('booking')
  const poll = '/public/' + await publish('poll')
  const vote = { name: 'Guest', choices: [start] }
  await request('/public/' + booked, vote)
  assert.deepEqual((await (await request(poll)).json()).slots, [slots[1]])
  assert.equal((await request(poll, vote)).status, 409)
  await request('/owner/' + booked, undefined, 'DELETE')
  assert.deepEqual((await (await request(poll)).json()).slots, slots)
})
