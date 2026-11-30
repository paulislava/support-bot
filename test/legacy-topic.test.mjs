import assert from 'node:assert/strict';
import test from 'node:test';
import { SupportBot, verifyReplyWebhook } from '../dist/index.js';

test('an operator reply in an earlier topic reaches the canonical account', {
  skip: !process.env.SUPPORT_TEST_DATABASE_URL,
}, async () => {
  const key = 'test-signing-key';
  const bot = new SupportBot({
    databaseUrl: process.env.SUPPORT_TEST_DATABASE_URL,
    botToken: 'test',
    adminChatId: 1,
    telegramSecret: 'test-secret-long-enough',
    serviceKeys: { PaulIsLavaTV: key },
    webhookOrigins: { PaulIsLavaTV: 'https://example.test' },
  });
  const originalFetch = globalThis.fetch;
  const threadId = 'e7ff4bb5-c514-4767-b952-a12d3236f0bc';
  const accountId = '7534ddef-35cb-4dd2-901e-dc499c3ce02e';
  const replies = [];
  const telegramCalls = [];
  bot.telegram = async (method, data) => { telegramCalls.push({method, data}); };
  globalThis.fetch = async (url, {headers, body}) => {
    assert.equal(url, 'https://example.test/reply');
    replies.push(verifyReplyWebhook(body, headers['x-support-timestamp'], headers['x-support-signature'], key));
    return new Response(null, {status: 204});
  };
  try {
    await bot.migrate();
    await bot.pool.query("INSERT INTO support_threads(id,service,user_id,webhook_url,telegram_topic_id) VALUES($1,'PaulIsLavaTV',$2,'https://example.test/reply',200)", [threadId, accountId]);
    await bot.pool.query('INSERT INTO support_topic_aliases VALUES (100,$1)', [threadId]);
    const update = {update_id: 10, message: {chat: {id: 1}, from: {id: 1}, message_thread_id: 100, message_id: 12, text: 'Answer'}};
    await bot.receiveTelegram(update);
    await bot.receiveTelegram(update);
    assert.deepEqual(replies.map(({userId, threadId, text}) => ({userId, threadId, text})),
      [{userId: accountId, threadId, text: 'Answer'}]);
    const callback = {id: 'callback', from: {id: 1}, message: {chat: {id: 1}, message_thread_id: 100}};
    await bot.receiveTelegram({callback_query: {...callback, data: 'support_info:00000000-0000-0000-0000-000000000000'}});
    await bot.receiveTelegram({callback_query: {...callback, data: `support_info:${accountId}`}});
    const info = telegramCalls.filter(({method}) => method === 'sendMessage');
    assert.equal(info.length, 1);
    assert.equal(info[0].data.message_thread_id, 100);

    const {rows} = await bot.pool.query('SELECT telegram_topic_id FROM support_threads WHERE id=$1', [threadId]);
    assert.equal(rows[0].telegram_topic_id, '200');
  } finally {
    globalThis.fetch = originalFetch;
    try {
      await bot.pool.query('DELETE FROM support_messages WHERE thread_id=$1', [threadId]);
      await bot.pool.query('DELETE FROM support_threads WHERE id=$1', [threadId]);
    } finally {
      await bot.close();
    }
  }
});
