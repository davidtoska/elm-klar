import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, api, sessionCookie, checkPage, problems } from './server.mjs';

// X2: the agent makes a survey link on a solved ticket, and the customer rates it without
// signing in.
let server;
let page;
let agent;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 30000 });
  agent = await sessionCookie(server.url, 'agent@helpdesk.test', 'helpdesk-agent-1');
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

async function visit(route, cookie) {
  await page.send('Network.clearBrowserCookies');
  if (cookie) {
    const [name, value] = cookie.split('=');
    await page.send('Network.setCookie', { name, value, url: server.url });
  }
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait(`location.origin === ${JSON.stringify(new URL(server.url).origin)} && document.readyState === "complete" && !!document.querySelector("h1")`, 'the page');
}

const see = words => page.wait(`document.body.innerText.includes(${JSON.stringify(words)})`, words);

// A solved, unrated ticket of a customer who reads this language.
async function solved(language, subject) {
  const customers = (await api(server.url, agent, 'GET', `/api/customers?language=${language}&pageSize=25`)).body.items;
  const topics = (await api(server.url, agent, 'GET', '/api/topics')).body.items;
  const made = await api(server.url, agent, 'POST', '/api/tickets', { subject, body: 'Something is wrong.', priority: 'normal', channel: 'email', customerId: customers[0].id, queueId: 1, tags: [] });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const id = made.body.ticket.id;
  const change = async status => {
    const t = (await api(server.url, agent, 'GET', `/api/tickets/${id}`)).body.ticket;
    const done = await api(server.url, agent, 'PUT', `/api/tickets/${id}`, { subject, status, priority: 'normal', queueId: 1, assigneeId: 1, tags: [], topicId: topics.find(x => x.parentId).id, version: t.version });
    assert.equal(done.status, 200, JSON.stringify(done.body));
  };
  await change('open'); // sets the contact reason that solving asks for
  await change('solved');
  return id;
}

const linkOf = async id => (await api(server.url, agent, 'POST', `/api/tickets/${id}/survey`, {})).body.url;

test('X2: an agent makes the link, the customer rates without signing in, and the ticket shows it', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  await page.setViewport(1280, 1000, { mobile: false });
  const id = await solved('en', 'X2 survey');
  await visit(`/tickets/${id}`, agent);
  await page.click('#make-survey-link');
  await page.wait('/\\/survey\\//.test(document.querySelector("#ticket-rating input")?.value || "")', 'the link');
  const link = await page.evaluate('document.querySelector("#ticket-rating input").value');
  assert.ok(link.startsWith(server.url + '/survey/'), link);

  await visit(new URL(link).pathname);
  await see('How did we do?');
  await see('X2 survey');
  assert.deepEqual(await checkPage(page), []);
  assert.equal(await page.evaluate('document.querySelectorAll("nav, aside").length'), 0, 'no shell');

  // Sending nothing says what is missing and moves there.
  await page.click('#survey-send');
  await see('Choose 1 to 5.');
  await page.wait('!!document.activeElement.closest("#survey-score, fieldset")', 'focus on the choice');
  await page.evaluate('Array.from(document.querySelectorAll("label")).find(l => l.innerText.includes("Dissatisfied") || l.innerText.includes("2 - ")).click()');
  await page.click('#survey-comment');
  await page.send('Input.insertText', { text: 'It took too long.' });
  await page.click('#survey-send');
  await see('Thank you for your rating');
  await page.wait('document.activeElement?.innerText?.includes("Thank you")', 'focus on the thanks');
  const ticket = (await api(server.url, agent, 'GET', `/api/tickets/${id}`)).body.ticket;
  assert.equal(ticket.csat, 2);
  assert.equal(ticket.csatComment, 'It took too long.');

  // The link has been used; the ticket shows the rating and offers no new one.
  await visit(new URL(link).pathname);
  await see('Thank you for your rating');
  await visit(`/tickets/${id}`, agent);
  await see('Rating: 2 of 5');
  await see('It took too long.');
  assert.equal(await page.evaluate('!!document.querySelector("#make-survey-link")'), false);
  assert.deepEqual(problems(page, /422|401/), []);
});

test("X2: the page is in the customer's language, can be switched, fits a phone and says when it is over", { timeout: 120000 }, async () => {
  page.errors.length = 0;
  await page.setViewport(390, 844, { mobile: true });
  const id = await solved('nb', 'X2 undersøkelse');
  const route = new URL(await linkOf(id), server.url).pathname;
  await visit(route);
  await see('Hvordan gjorde vi det?');
  await see('Send vurdering');
  assert.ok(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), 'no sideways scroll');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#survey-language');
  await see('How did we do?');
  await page.click('#survey-language');
  await see('Hvordan gjorde vi det?');

  // The desk opens the ticket again while the page is up: the answer is refused and the page says why.
  const t = (await api(server.url, agent, 'GET', `/api/tickets/${id}`)).body.ticket;
  const open = await api(server.url, agent, 'PUT', `/api/tickets/${id}`, { subject: t.subject, status: 'open', priority: t.priority, queueId: t.queueId, assigneeId: t.assigneeId, tags: [], topicId: t.topicId, version: t.version });
  assert.equal(open.status, 200, JSON.stringify(open.body));
  await page.evaluate('Array.from(document.querySelectorAll("label")).find(l => l.innerText.includes("5 - ")).click()');
  await page.click('#survey-send');
  await see('Vi jobber med saken igjen');

  await visit('/survey/finnes-ikke');
  await page.wait('!!document.querySelector("h1") && !document.querySelector("#survey-send")', 'no survey');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /404|409|401/), []);
  await page.setViewport(1280, 1000, { mobile: false });
});

test('X2: an observer sees no button for the link', { timeout: 60000 }, async () => {
  const id = await solved('en', 'X2 observer');
  const observer = await sessionCookie(server.url, 'observer@helpdesk.test', 'helpdesk-observer-1');
  await visit(`/tickets/${id}`, observer);
  await see('The customer has not rated this ticket.');
  assert.equal(await page.evaluate('!!document.querySelector("#make-survey-link")'), false);
  assert.equal((await api(server.url, observer, 'POST', `/api/tickets/${id}/survey`, {})).status, 403);
});
