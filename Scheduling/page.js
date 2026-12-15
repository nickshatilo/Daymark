const find = selector => document.querySelector(selector)
const endpoint = '/public/' + location.pathname.split('/').pop()
const format = (seconds, options) => new Date(seconds * 1000).toLocaleString(undefined, options)
const time = seconds => format(seconds, { hour: 'numeric', minute: '2-digit' })
const day = seconds => format(seconds, { weekday: 'long', month: 'long', day: 'numeric', year: 'numeric' })
const form = find('form')
const statusText = find('#status')
const button = find('button')
let booking
async function load() {
  const response = await fetch(endpoint)
  if (!response.ok) throw new Error()
  const page = await response.json()
  booking = page.kind === 'booking'
  find('#title').textContent = page.title
  find('#zone').textContent = Intl.DateTimeFormat().resolvedOptions().timeZone
  find('#info').textContent = ''
  if (page.selected) {
    const download = find('#calendar')
    download.href = endpoint + '/event.ics'
    download.hidden = false
    statusText.textContent = 'Confirmed for ' + day(page.selected) + ' at ' + time(page.selected)
    return
  }
  const slots = page.slots.filter(slot => slot.start * 1000 > Date.now())
  if (!slots.length) {
    statusText.textContent = 'No times remaining.'
    return
  }
  find('#info').textContent = booking ? 'Choose one time to book.' : 'Select every time that works for you.'
  button.textContent = booking ? 'Book meeting' : 'Send availability'
  let group, date
  for (const slot of slots) {
    if (day(slot.start) !== date) {
      date = day(slot.start)
      const heading = document.createElement('h2')
      heading.textContent = date
      group = document.createElement('section')
      find('#slots').append(heading, group)
    }
    const label = document.createElement('label')
    const input = document.createElement('input')
    input.type = booking ? 'radio' : 'checkbox'
    input.name = 'time'
    input.value = slot.start
    const text = document.createElement('span')
    text.textContent = time(slot.start) + ' – ' + time(slot.end)
    label.append(input, text)
    group.append(label)
  }
  form.hidden = false
  statusText.textContent = 'Only the organizer can see your name and response.'
}
form.addEventListener('submit', async event => {
  event.preventDefault()
  const choices = new FormData(form).getAll('time').map(Number)
  const name = find('#name').value.trim()
  if (!name || !choices.length) {
    statusText.textContent = 'Enter your name and select a time.'
    return
  }
  button.disabled = true
  try {
    const result = await fetch(endpoint, { method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ choices, name }) })
    if (!result.ok) {
      statusText.textContent = result.status === 409 ? 'That time was just taken. Reload to check availability.' : 'Could not save your response.'
      button.disabled = false
      return
    }
    form.hidden = true
    find('#info').textContent = ''
    statusText.textContent = 'Your response was saved.'
    if (booking) await load()
  } catch {
    statusText.textContent = 'Unable to confirm your response. Check with the organizer before resubmitting.'
  }
})
load().catch(() => { statusText.textContent = 'This link is unavailable or has expired.' })
