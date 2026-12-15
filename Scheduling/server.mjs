import { createServer } from 'node:http'
import { randomBytes, timingSafeEqual, createHash } from 'node:crypto'
import { DatabaseSync } from 'node:sqlite'
import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

const page = readFileSync(new URL('./page.html', import.meta.url))
const script = readFileSync(new URL('./page.js', import.meta.url))
const digest = value => createHash('sha256').update(value).digest()
const now = () => Math.floor(Date.now() / 1000)
const check = (condition, status = 400) => {
  if (!condition) throw Object.assign(new Error('Invalid request'), { status })
}
const clean = (text, max) => {
  check(typeof text === 'string' && text.trim().length > 0 && text.length <= max && !/[\x00-\x1f]/.test(text))
  return text.trim()
}

async function body(req) {
  check(req.headers['content-type']?.split(';')[0] === 'application/json', 415)
  const chunks = []
  let length = 0
  for await (const chunk of req) {
    length += chunk.length
    check(length <= 32768, 413)
    chunks.push(chunk)
  }
  const input = JSON.parse(Buffer.concat(chunks).toString())
  check(input && typeof input === 'object')
  return input
}

function invitation(row) {
  const { selected, ends, title, id } = row
  check(selected != null, 404)
  const utc = value => new Date(value * 1000).toISOString().replace(/[-:]/g, '').replace(/\.000/, '')
  const fold = line => {
    let count = 0, output = ''
    for (const char of line) {
      const size = Buffer.byteLength(char)
      if (count + size > 75) {
        output += '\r\n '
        count = 1
      }
      count += size
      output += char
    }
    return output
  }
  return [
    'BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//Daymark//Scheduling//EN',
    'BEGIN:VEVENT', 'UID:' + digest(id).toString('hex') + '@daymark',
    'DTSTAMP:' + utc(now()), 'DTSTART:' + utc(selected), 'DTEND:' + utc(ends),
    'SUMMARY:' + title.replace(/[\\;,]/g, '\\$&'), 'END:VEVENT', 'END:VCALENDAR', ''
  ].map(fold).join('\r\n')
}

export function schedulingService({ file, owner }) {
  check(typeof owner === 'string' && owner.length >= 32)
  const db = new DatabaseSync(file)
  db.exec(`
    CREATE TABLE IF NOT EXISTS pages (
      id TEXT PRIMARY KEY, title TEXT NOT NULL, kind TEXT NOT NULL, slots TEXT NOT NULL, expires INTEGER NOT NULL,
      selected INTEGER, ends INTEGER
    );
    CREATE TABLE IF NOT EXISTS replies (
      page TEXT REFERENCES pages(id) ON DELETE CASCADE,
      name TEXT NOT NULL, choices TEXT NOT NULL
    );
    PRAGMA foreign_keys=ON;
  `)
  const run = (sql, ...args) => db.prepare(sql).run(...args)
  const all = (sql, ...args) => db.prepare(sql).all(...args)
  function view(row, admin) {
    const { id, title, kind, selected } = row
    let slots = JSON.parse(row.slots)
    if (!admin) {
      if (selected != null) slots = slots.filter(slot => slot.start === selected)
      else {
        const busy = all('SELECT selected, ends FROM pages WHERE ends > ?', now())
        slots = slots.filter(slot => slot.start > now() &&
          !busy.some(other => other.selected < slot.end && other.ends > slot.start))
      }
    }
    const result = { id, title, kind, selected, slots }
    if (admin) {
      result.replies = all('SELECT name, choices FROM replies WHERE page=? ORDER BY rowid', id)
        .map(r => ({ name: r.name, choices: JSON.parse(r.choices) }))
    }
    return result
  }

  function reserve(row, slot) {
    const { start, end } = slot
    check(row.selected == null && start > now(), 409)
    check(!all('SELECT 1 FROM pages WHERE selected < ? AND ends > ? LIMIT 1', end, start).length, 409)
    run('UPDATE pages SET selected=?, ends=? WHERE id=?', start, end, row.id)
  }

  const server = createServer(async (req, res) => {
    res.setHeader('Cache-Control', 'no-store')
    res.setHeader('Referrer-Policy', 'no-referrer')
    res.setHeader('X-Content-Type-Options', 'nosniff')
    res.setHeader('Content-Security-Policy', "default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; form-action 'none'")
    const answer = (value, status = 200) => {
      res.writeHead(status, { 'Content-Type': 'application/json' })
      res.end(JSON.stringify(value))
    }
    try {
      const url = new URL(req.url, 'http://localhost')
      const method = req.method
      if (method === 'GET' && (url.pathname === '/page.js' || /^\/s\/[a-f0-9]{40}$/.test(url.pathname))) {
        const js = url.pathname === '/page.js'
        res.writeHead(200, { 'Content-Type': js ? 'text/javascript' : 'text/html; charset=utf-8' })
        return res.end(js ? script : page)
      }
      const path = /^\/(owner|public)(?:\/([a-f0-9]{40}))?(\/event\.ics)?$/.exec(url.pathname)
      check(path, 404)
      const [, scope, id] = path
      const admin = scope === 'owner'
      if (admin) check(timingSafeEqual(digest(req.headers.authorization || ''), digest('Bearer ' + owner)), 401)
      run('DELETE FROM pages WHERE expires < ?', now())
      if (path[3]) {
        check(id && !admin && method === 'GET', 404)
        const [row] = all('SELECT * FROM pages WHERE id=?', id)
        check(row, 404)
        const calendar = invitation(row)
        res.writeHead(200, {
          'Content-Type': 'text/calendar; charset=utf-8',
          'Content-Disposition': 'attachment; filename="Daymark.ics"'
        })
        return res.end(calendar)
      }
      if (!id) {
        check(admin, 404)
        if (method === 'GET') return answer(all('SELECT * FROM pages ORDER BY rowid DESC').map(row => view(row, true)))
        check(method === 'POST', 405)
        const { title, kind, slots } = await body(req)
        check(kind === 'booking' || kind === 'poll')
        check(Array.isArray(slots) && slots.length > 0 && slots.length <= 96)
        const times = slots.map(slot => {
          check(slot && typeof slot === 'object')
          const { start, end } = slot
          check(Number.isSafeInteger(start) && Number.isSafeInteger(end) &&
            start > now() && end <= now() + 366 * 86400 && end > start && end - start <= 86400)
          return { start, end }
        }).sort((a, b) => a.start - b.start)
        check(new Set(times.map(t => t.start)).size === times.length)
        const key = randomBytes(20).toString('hex')
        run('INSERT INTO pages(id,title,kind,slots,expires) VALUES (?,?,?,?,?)',
          key, clean(title, 120), kind, JSON.stringify(times), Math.max(...times.map(t => t.end)) + 7 * 86400)
        return answer({ id: key }, 201)
      }
      if (admin && method === 'DELETE') {
        run('DELETE FROM pages WHERE id=?', id)
        return answer({ removed: true })
      }
      if (method === 'GET') {
        const [row] = all('SELECT * FROM pages WHERE id=?', id)
        check(row, 404)
        return answer(view(row, admin))
      }
      check(method === 'POST', 405)
      const input = await body(req)
      db.exec('BEGIN IMMEDIATE')
      try {
        const [row] = all('SELECT * FROM pages WHERE id=?', id)
        check(row, 404)
        check(row.selected == null, 409)
        const slots = JSON.parse(row.slots)
        const choices = input.choices
        check(Array.isArray(choices) && choices.length && choices.length <= slots.length &&
          new Set(choices).size === choices.length && choices.every(t => slots.some(slot => slot.start === t && t > now())))
        const offered = view(row, false).slots
        check(choices.every(t => offered.some(slot => slot.start === t)), 409)
        if (admin || row.kind === 'booking') {
          check(choices.length === 1)
          reserve(row, slots.find(slot => slot.start === choices[0]))
        }
        if (!admin) {
          check(all('SELECT COUNT(*) AS n FROM replies WHERE page=?', id)[0].n < 250, 429)
          run('INSERT INTO replies(page,name,choices) VALUES (?,?,?)', id, clean(input.name, 80), JSON.stringify(choices))
        }
        db.exec('COMMIT')
      } catch (error) {
        db.exec('ROLLBACK')
        throw error
      }
      answer({ accepted: true })
    } catch (error) {
      const status = error.status || (error instanceof SyntaxError ? 400 : 500)
      answer({ error: status === 409 ? 'Time no longer available' : 'Request could not be completed' }, status)
    }
  })
  server.on('close', () => db.close())
  return server
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.umask(0o077)
  const owner = process.env.DAYMARK_OWNER
  if (!owner || owner.length < 32) throw new Error('Set DAYMARK_OWNER to a private random value of at least 32 characters.')
  schedulingService({ file: process.env.DAYMARK_DB || 'daymark.sqlite', owner })
    .listen(Number(process.env.PORT || 8787), '127.0.0.1')
}
