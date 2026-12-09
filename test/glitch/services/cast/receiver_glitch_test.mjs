import test from 'node:test';
import assert from 'node:assert/strict';
import {ComicReceiverGlitch, startCastReceiverGlitch} from '../../../../web/cast_glitch/receiver_glitch.mjs';

const pages = Array.from({length: 5}, (_, i) => `http://192.168.0.2:4567/token/${i}`);
const load = {v: 1, type: 'LOAD', id: 'chapter', manifest: 'http://192.168.0.2:4567/token/manifest', page: 0};
function setup(options = {}) {
  const sent = [], shown = [];
  const reader = new ComicReceiverGlitch({
    manifest: async () => ({id: 'chapter', title: 'Comic', pages, rightToLeft: true}),
    image: async url => url,
    display: (image, state) => shown.push([image, state.page]),
    send: message => sent.push(message),
    ...options,
  });
  return {reader, sent, shown};
}

test('phone controls, RTL remote keys, clamping and stale session filtering', async () => {
  const {reader, sent} = setup();
  await reader.receive(load);
  assert.equal(sent.at(-1).loaded, true);
  await reader.key('ArrowLeft');
  assert.equal(reader.page, 1);
  await reader.receive({v: 1, id: 'other', type: 'PAGE', page: 3});
  assert.equal(reader.page, 1);
  await reader.receive({v: 1, id: 'chapter', type: 'PAGE', page: 99});
  assert.equal(reader.page, 4);
  await reader.key('Enter');
  assert.equal(reader.fitWidth, true);
  assert.ok(reader.images.size <= 3);
});

test('a slow image cannot replace the latest requested page or a stopped session', async () => {
  let finish;
  const {reader, shown} = setup({image: url => url === pages[1] ? new Promise(resolve => { finish = resolve; }) : Promise.resolve(url)});
  await reader.receive(load);
  const slow = reader.show(1);
  await reader.show(2);
  finish(pages[1]);
  await slow;
  assert.equal(reader.page, 2);
  assert.equal(shown.at(-1)[0], pages[2]);
  const pending = reader.show(3);
  reader.clear();
  await pending;
  assert.equal(reader.loaded, false);
  assert.equal(shown.at(-1)[0], pages[2]);
});

test('image failures keep the last displayed page and do not mark new progress', async () => {
  const {reader, sent} = setup({image: async url => { if (url === pages[1]) throw new Error('offline'); return url; }});
  await reader.receive(load);
  await reader.show(1);
  assert.equal(reader.page, 0);
  assert.equal(sent.at(-1).type, 'ERROR');
  assert.equal(sent.filter(value => value.type === 'STATE').length, 1);
});

test('manifest cannot expand relay access outside its token path', async () => {
  const {reader, sent} = setup({manifest: async () => ({id: 'chapter', pages: ['http://192.168.0.2:4567/private']})});
  await reader.receive(load);
  assert.equal(reader.loaded, false);
  assert.equal(sent.at(-1).type, 'ERROR');
});

test('TV comic overlay shows page numbers without covering the image with its title', async t => {
  const previous = globalThis.cast;
  t.after(() => { globalThis.cast = previous; });
  globalThis.cast = {framework: {messages: {MessageType: {LOAD: 'LOAD'}}, system: {MessageType: {JSON: 'JSON'}}}};
  const nodes = Object.fromEntries(['#comic', '#status', '#idle', 'cast-media-player'].map(key => [key, {
    classList: {toggle() {}},
    addEventListener() {},
    replaceChildren(image) { this.image = image; },
  }]));
  const context = {addCustomMessageListener() {}, sendCustomMessage() {}, setApplicationState() {}, start() {}};
  const player = {setMessageInterceptor() {}};
  const document = {querySelector: key => nodes[key], addEventListener() {}, createElement: () => ({style: {}, appendChild(image) { this.image = image; }})};
  const reader = startCastReceiverGlitch(context, player, document);
  reader.manifest = async () => ({id: 'chapter', title: 'Comic', pages});
  reader.image = async url => ({src: url});
  await reader.receive(load);
  assert.equal(nodes['#status'].textContent, '1 / 5');
  assert.equal(nodes['#status'].hidden, false);
  assert.equal(nodes['#comic'].image.alt, 'Comic');
  await reader.show(3);
  assert.equal(nodes['#status'].textContent, '4 / 5');
  reader.manifest = async () => ({id: 'chapter', pages, splitWidePages: true, splitRightFirst: true});
  reader.image = async url => ({src: url, style: {}, naturalWidth: 1600, naturalHeight: 1000});
  await reader.receive(load);
  assert.equal(nodes['#comic'].image.className, 'split-page');
  assert.equal(nodes['#comic'].image.image.style.left, '-100%');
  await reader.step(1);
  assert.equal(nodes['#comic'].image.image.style.left, '0');
});

test('webtoon scrolls within images and keeps its adjustable narrow width', async () => {
  const scrolled = [], fetched = [];
  const {reader, sent} = setup({
    manifest: async () => ({id: 'chapter', pages, webtoon: true}),
    image: async url => { fetched.push(url); return url; },
    scroll: direction => scrolled.push(direction),
  });
  await reader.receive(load);
  assert.equal(reader.fitWidth, true);
  assert.equal(sent.at(-1).widthPercent, 55);
  assert.deepEqual(fetched, [pages[0]]);
  for (const key of ['PageDown', 'PageUp', 'ArrowDown', 'Enter']) await reader.key(key);
  assert.deepEqual(scrolled, [1, -1, 1, 1]);
  assert.equal(reader.page, 0);
  await reader.receive({v: 1, id: 'chapter', type: 'FIT', fitWidth: false});
  assert.equal(reader.fitWidth, true);
  for (const [widthPercent, expected] of [[70, 70], [999, 100], [-1, 35], [NaN, 35]]) {
    await reader.receive({v: 1, id: 'chapter', type: 'WIDTH', widthPercent});
    assert.equal(sent.at(-1).widthPercent, expected);
  }
  await reader.receive({v: 1, id: 'chapter', type: 'PAGE', page: 3});
  assert.equal(reader.page, 3);
  reader.manifest = async () => ({id: 'chapter', pages});
  await reader.receive(load);
  assert.equal(reader.webtoon, false);
  assert.equal(reader.fitWidth, false);
  await reader.key('PageDown');
  assert.equal(reader.page, 1);
});

test('rapid page steps use requested position and precise drags validate their range and session', async () => {
  let finish;
  const scrolls = [];
  const {reader, sent} = setup({
    image: url => url === pages[1] ? new Promise(resolve => { finish = resolve; }) : Promise.resolve(url),
    scroll: (...args) => scrolls.push(args),
  });
  await reader.receive(load);
  assert.equal(sent.at(-1).touchpad, true);
  const first = reader.receive({v: 1, id: 'chapter', type: 'STEP', direction: 1});
  await reader.receive({v: 1, id: 'chapter', type: 'STEP', direction: 1});
  finish(pages[1]); await first;
  assert.equal(reader.page, 2);
  await reader.receive({v: 1, id: 'chapter', type: 'SCROLL_BY', screens: .2});
  assert.deepEqual(scrolls, []);
  await reader.receive({v: 1, id: 'chapter', type: 'FIT', fitWidth: true});
  for (const screens of [.125, -.05, 2, NaN, '0.2']) await reader.receive({v: 1, id: 'chapter', type: 'SCROLL_BY', screens});
  await reader.receive({v: 1, id: 'old', type: 'SCROLL_BY', screens: .3});
  assert.deepEqual(scrolls, [[.125, true], [-.05, true]]);
  assert.equal(reader.page, 2);
});

test('preview interrupts pending pages, renders text safely, and yields to comic or video', async t => {
  const previous = globalThis.cast;
  t.after(() => { globalThis.cast = previous; });
  globalThis.cast = {framework: {messages: {MessageType: {LOAD: 'LOAD'}}, system: {MessageType: {JSON: 'JSON'}}}};
  const nodes = Object.fromEntries(['#comic', '#status', '#idle', 'cast-media-player', '#preview', '#preview-title', '#preview-description', '#preview-cover'].map(key => [key, {
    classList: {toggle() {}}, addEventListener() {},
    replaceChildren(...children) { this.children = children; },
    removeAttribute(name) { delete this[name]; },
  }]));
  let receive, videoLoad, stops = 0;
  const context = {addCustomMessageListener(ns, callback) { receive = callback; }, sendCustomMessage() {}, setApplicationState() {}, start() {}};
  const player = {setMessageInterceptor(type, callback) { videoLoad = callback; }, stop() { stops++; }};
  const reader = startCastReceiverGlitch(context, player, {querySelector: key => nodes[key], addEventListener() {}});
  reader.manifest = async () => ({id: 'chapter', pages});
  reader.image = async url => ({src: url});
  await reader.receive(load);
  receive({data: {v: 1, id: 'preview', type: 'PREVIEW', title: '<script>bad()</script>', description: 'Description', cover: 'javascript:bad()'}});
  assert.equal(stops, 1);
  assert.equal(reader.pages.length, 0);
  assert.equal(nodes['#preview-title'].textContent, '<script>bad()</script>');
  assert.equal(nodes['#preview-cover'].src, undefined);
  assert.equal(nodes['#preview'].hidden, false);
  assert.equal(nodes['#comic'].hidden, true);
  await reader.receive(load);
  assert.equal(nodes['#preview'].hidden, true);
  receive({data: {v: 1, id: 'preview', type: 'PREVIEW', title: 'Title', cover: pages[0]}});
  assert.equal(nodes['#preview-cover'].src, pages[0]);
  videoLoad({});
  assert.equal(nodes['#preview'].hidden, true);
  assert.equal(nodes['cast-media-player'].hidden, false);
});

test('wide pages split in reading order, including unseen pages and last-page halves', async () => {
  for (const rightFirst of [false, true]) {
    const {reader, sent} = setup({
      manifest: async () => ({id: 'chapter', pages, splitWidePages: true, splitRightFirst: rightFirst}),
      image: async url => ({src: url, naturalWidth: url === pages[1] ? 600 : 1600, naturalHeight: 1000}),
    });
    await reader.receive(load);
    assert.equal(reader.split, true);
    assert.equal(reader.splitRightFirst, rightFirst);
    assert.equal(reader.half, 0);
    await reader.receive({v: 1, id: 'chapter', type: 'STEP', direction: 1});
    assert.equal(reader.page, 0);
    assert.equal(reader.half, 1);
    assert.equal(sent.at(-1).hasPrevious, true);
    await reader.step(1);
    assert.equal(reader.page, 1);
    assert.equal(reader.split, false);
    await reader.step(-1);
    assert.equal(reader.page, 0);
    assert.equal(reader.half, 1);
    await reader.show(4);
    assert.equal(sent.at(-1).hasNext, true);
    await reader.step(1);
    assert.equal(reader.half, 1);
    assert.equal(sent.at(-1).hasNext, false);
    await reader.step(1);
    assert.equal(reader.half, 1);
  }
});

test('webtoon stays continuous even when split is enabled', async () => {
  const {reader} = setup({
    manifest: async () => ({id: 'chapter', pages, splitWidePages: true, webtoon: true}),
    image: async () => ({naturalWidth: 1600, naturalHeight: 1000}),
  });
  await reader.receive(load);
  assert.equal(reader.split, false);
  await reader.step(1);
  assert.equal(reader.page, 1);
});
