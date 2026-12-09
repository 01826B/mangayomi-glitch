export const namespace = 'urn:x-cast:com.mangayomi.glitch.reader';

export class ComicReceiverGlitch {
  constructor({manifest, image, display, send, scroll = () => {}}) {
    this.manifest = manifest;
    this.image = image;
    this.display = display;
    this.send = send;
    this.scroll = scroll;
    this.images = new Map();
    this.revision = 0;
    this.clear();
  }

  clear() {
    this.revision++;
    this.id = null;
    this.pages = [];
    this.page = this.requested = 0;
    this.fitWidth = false;
    this.webtoon = false;
    this.widthPercent = 55;
    this.loaded = false;
    this.half = this.requestedHalf = 0;
    this.split = this.splitWidePages = this.splitRightFirst = false;
    this.title = '';
    this.images.clear();
  }

  state() {
    if (this.id) this.send({v: 1, type: 'STATE', id: this.id, page: this.page, count: this.pages.length, fitWidth: this.fitWidth, widthPercent: this.widthPercent, loaded: this.loaded === true, touchpad: true, hasPrevious: this.page > 0 || this.half > 0, hasNext: this.page + 1 < this.pages.length || (this.split && this.half === 0)});
  }

  async receive(data) {
    if (!data || data.v !== 1 || typeof data.id !== 'string' || data.id.length > 128) return;
    if (data.type === 'LOAD') {
      const url = new URL(data.manifest);
      if (!['http:', 'https:'].includes(url.protocol)) return;
      this.clear();
      const revision = this.revision;
      this.id = data.id;
      this.loaded = false;
      try {
        const value = await this.manifest(url.href);
        if (revision !== this.revision) return;
        if (value.id !== data.id || !Array.isArray(value.pages) || !value.pages.length || value.pages.length > 20000) throw new Error('manifest');
        const prefix = url.pathname.slice(0, url.pathname.lastIndexOf('/') + 1);
        this.pages = value.pages.map(value => {
          const page = new URL(value);
          if (page.origin !== url.origin || !page.pathname.startsWith(prefix)) throw new Error('page');
          return page.href;
        });
        this.title = String(value.title || '').slice(0, 512);
        this.rightToLeft = value.rightToLeft === true;
        this.webtoon = value.webtoon === true;
        this.splitWidePages = value.splitWidePages === true && !this.webtoon;
        this.splitRightFirst = value.splitRightFirst === true;
        this.fitWidth = this.webtoon;
        await this.show(Number.isInteger(data.page) ? data.page : 0);
      } catch (_) {
        if (revision === this.revision) this.send({v: 1, type: 'ERROR', id: this.id});
      }
      return;
    }
    if (data.id !== this.id || !this.pages.length) return;
    if (data.type === 'PAGE' && Number.isInteger(data.page)) await this.show(data.page);
    else if (data.type === 'STEP' && [1, -1].includes(data.direction)) await this.step(data.direction);
    else if (data.type === 'SCROLL_BY' && this.loaded && this.fitWidth && Number.isFinite(data.screens) && Math.abs(data.screens) <= 1) this.scroll(data.screens, true);
    else if (data.type === 'FIT' && typeof data.fitWidth === 'boolean') {
      this.fitWidth = this.webtoon || data.fitWidth;
      this.display(null, this);
      this.state();
    } else if (data.type === 'WIDTH' && this.webtoon && Number.isFinite(data.widthPercent)) {
      this.widthPercent = Math.max(35, Math.min(100, data.widthPercent));
      this.display(null, this);
      this.state();
    } else if (data.type === 'SCROLL' && [1, -1].includes(data.direction)) this.scroll(data.direction);
    else if (data.type === 'STATUS') this.state();
    else if (data.type === 'STOP') this.clear();
  }

  _image(index) {
    const url = this.pages[index];
    if (!this.images.has(url)) {
      const image = Promise.resolve().then(() => this.image(url));
      this.images.set(url, image);
      image.catch(() => { if (this.images.get(url) === image) this.images.delete(url); });
      while (this.images.size > 3) this.images.delete(this.images.keys().next().value);
    }
    return this.images.get(url);
  }

  async step(direction) {
    if (direction > 0 && this.split && this.requested === this.page && this.requestedHalf === 0) {
      return this.show(this.page, 1);
    }
    if (direction < 0 && this.requestedHalf > 0) return this.show(this.requested, 0);
    const next = this.requested + direction;
    if (next < 0 || next >= this.pages.length) return;
    return this.show(next, direction < 0 ? 1 : 0);
  }

  async show(index, half = 0) {
    if (!this.pages.length) return;
    index = Math.max(0, Math.min(index, this.pages.length - 1));
    this.requested = index;
    this.requestedHalf = half;
    const revision = ++this.revision;
    try {
      const image = await this._image(index);
      if (revision !== this.revision) return;
      this.page = index;
      this.split = this.splitWidePages && image.naturalWidth > image.naturalHeight * 1.2;
      this.half = this.requestedHalf = this.split ? half : 0;
      this.loaded = true;
      this.display(image, this);
      this.state();
      if (!this.webtoon && index + 1 < this.pages.length) this._image(index + 1).catch(() => {});
    } catch (_) {
      if (revision === this.revision) this.send({v: 1, type: 'ERROR', id: this.id});
    }
  }

  async key(key) {
    if (!this.pages.length) return false;
    if (key === 'ArrowLeft' || key === 'ArrowRight') {
      const next = (key === 'ArrowRight') !== this.rightToLeft;
      await this.step(next ? 1 : -1);
    } else if (key === 'PageDown' || key === 'PageUp') {
      const direction = key === 'PageDown' ? 1 : -1;
      if (this.webtoon) this.scroll(direction);
      else await this.step(direction);
    }
    else if (key === 'Home' || key === 'End') await this.show(key === 'Home' ? 0 : this.pages.length - 1);
    else if (key === 'ArrowUp' || key === 'ArrowDown') this.scroll(key === 'ArrowUp' ? -1 : 1);
    else if (key === 'Enter' || key === ' ') {
      if (this.webtoon) { this.scroll(1); return true; }
      this.fitWidth = !this.fitWidth;
      this.display(null, this);
      this.state();
    } else return false;
    return true;
  }
}

export function startCastReceiverGlitch(context, player, document) {
  const comic = document.querySelector('#comic');
  const status = document.querySelector('#status');
  const idle = document.querySelector('#idle');
  const video = document.querySelector('cast-media-player');
  const preview = document.querySelector('#preview');
  let webtoonId = null;
  let scrollFrame = false;
  const updateProgress = () => {
    scrollFrame = false;
    if (!reader.webtoon || webtoonId !== reader.id || comic.hidden) return;
    const bounds = comic.getBoundingClientRect();
    const atEnd = comic.scrollTop + comic.clientHeight >= comic.scrollHeight - 2;
    const image = atEnd ? comic.lastElementChild : document.elementFromPoint(bounds.left + bounds.width / 2, bounds.top + Math.min(32, bounds.height / 4));
    if (image?.parentElement !== comic || !image.complete || !image.naturalWidth) return;
    const page = Number(image.dataset.page);
    if (!Number.isInteger(page) || page < 0 || page >= reader.pages.length || page === reader.page) return;
    delete comic.children[reader.page]?.dataset.current;
    image.dataset.current = 'true';
    reader.page = reader.requested = page;
    status.textContent = `${page + 1} / ${reader.pages.length}`;
    reader.state();
  };
  const scheduleProgress = () => {
    if (scrollFrame) return;
    scrollFrame = true;
    requestAnimationFrame(updateProgress);
  };
  const webtoonPage = (state, index, loaded) => {
    const image = loaded || document.createElement('img');
    image.dataset.page = String(index);
    image.alt = '';
    if (loaded) image.dataset.loaded = 'true';
    else {
      const session = state.id;
      image.loading = 'lazy';
      image.decoding = 'async';
      image.addEventListener('load', () => {
        image.dataset.loaded = 'true';
        scheduleProgress();
      });
      image.addEventListener('error', () => {
        if (reader.id !== session || image.parentElement !== comic) return;
        const bounds = image.getBoundingClientRect();
        if (bounds.top < comic.clientHeight && bounds.bottom > 0) reader.send({v: 1, type: 'ERROR', id: session});
      });
      image.src = state.pages[index];
    }
    return image;
  };
  const reader = new ComicReceiverGlitch({
    manifest: async url => {
      const controller = new AbortController();
      const timeout = setTimeout(() => controller.abort(), 20000);
      try {
        const response = await fetch(url, {signal: controller.signal});
        if (!response.ok) throw new Error('manifest');
        return await response.json();
      } finally { clearTimeout(timeout); }
    },
    image: url => new Promise((resolve, reject) => {
      const image = new Image();
      const timeout = setTimeout(() => { image.src = ''; reject(new Error('image_timeout')); }, 20000);
      image.onload = () => { clearTimeout(timeout); resolve(image); };
      image.onerror = error => { clearTimeout(timeout); reject(error); };
      image.src = url;
    }),
    display: (image, state) => {
      const current = state.webtoon && !image ? comic.children[state.page] : null;
      const offset = current?.clientHeight ? (comic.scrollTop - current.offsetTop) / current.clientHeight : 0;
      if (state.webtoon) comic.style.setProperty('--comic-width', `${state.widthPercent}%`);
      comic.classList.toggle('webtoon', state.webtoon);
      comic.classList.toggle('width', state.fitWidth);
      comic.hidden = false;
      if (image) {
        if (state.webtoon) {
          if (webtoonId !== state.id) {
            comic.replaceChildren(...state.pages.map((_, index) => webtoonPage(state, index, index === state.page ? image : null)));
            webtoonId = state.id;
          } else comic.replaceChild(webtoonPage(state, state.page, image), comic.children[state.page]);
          const previous = comic.querySelector('[data-current]');
          if (previous) delete previous.dataset.current;
          comic.children[state.page].dataset.current = 'true';
          comic.scrollTop = comic.children[state.page].offsetTop;
        } else {
          webtoonId = null;
          image.alt = state.title;
          if (state.split) {
            const frame = document.createElement('div');
            frame.className = 'split-page';
            frame.style.width = `min(100vw, ${50 * image.naturalWidth / image.naturalHeight}vh)`;
            frame.style.aspectRatio = `${image.naturalWidth / 2} / ${image.naturalHeight}`;
            image.style.left = (state.splitRightFirst !== (state.half === 1)) ? '-100%' : '0';
            frame.appendChild(image);
            comic.replaceChildren(frame);
          } else {
            if (image.style) image.style.left = '';
            comic.replaceChildren(image);
          }
          comic.scrollTop = 0;
        }
      } else if (current) comic.scrollTop = current.offsetTop + offset * current.clientHeight;
      video.hidden = idle.hidden = true;
      if (preview) preview.hidden = true;
      status.hidden = false;
      status.textContent = `${state.page + 1} / ${state.pages.length}`;
      context.setApplicationState(state.title);
    },
    send: message => context.sendCustomMessage(namespace, undefined, message),
    scroll: (amount, precise = false) => comic.scrollBy({top: amount * comic.clientHeight * (precise ? 1 : .8), behavior: precise ? 'instant' : 'smooth'}),
  });
  comic.addEventListener('scroll', scheduleProgress, {passive: true});
  context.addCustomMessageListener(namespace, event => {
    let data = event.data;
    try { if (typeof data === 'string') data = JSON.parse(data); } catch (_) { return; }
    if (data?.v !== 1) return;
    if (data.type === 'PREVIEW' && typeof data.id === 'string' && data.id.length <= 128 && preview) {
      reader.clear();
      player.stop();
      webtoonId = null;
      comic.replaceChildren();
      comic.hidden = status.hidden = idle.hidden = video.hidden = true;
      preview.hidden = false;
      const title = String(data.title || '').slice(0, 512);
      document.querySelector('#preview-title').textContent = title;
      document.querySelector('#preview-description').textContent = String(data.description || '').slice(0, 4000);
      const cover = document.querySelector('#preview-cover');
      cover.hidden = true;
      cover.removeAttribute('src');
      try {
        const url = new URL(data.cover);
        if (['http:', 'https:'].includes(url.protocol) && !url.username && !url.password) {
          cover.onload = () => { cover.hidden = false; };
          cover.onerror = () => { cover.hidden = true; };
          cover.src = url.href;
        }
      } catch (_) {}
      context.setApplicationState(title);
      return;
    }
    if (data.type === 'STOP' && data.id === reader.id) {
      comic.replaceChildren();
      comic.hidden = status.hidden = true;
      idle.hidden = false;
    }
    if (data.type === 'LOAD') player.stop();
    reader.receive(data).catch(() => {});
  });
  const types = globalThis.cast.framework.messages.MessageType;
  player.setMessageInterceptor(types.LOAD, request => {
    reader.clear();
    webtoonId = null;
    comic.replaceChildren();
    comic.hidden = status.hidden = idle.hidden = true;
    video.hidden = false;
    if (preview) preview.hidden = true;
    return request;
  });
  for (const name of ['SEEK', 'QUEUE_UPDATE', 'PLAY', 'PAUSE', 'STOP']) {
    if (!types[name]) continue;
    player.setMessageInterceptor(types[name], request => {
      if (!reader.pages.length) return request;
      if (name === 'SEEK' && Number.isFinite(request.currentTime)) reader.show(Math.round(request.currentTime));
      if (name === 'QUEUE_UPDATE' && Number.isInteger(request.jump)) reader.step(request.jump);
      if (name === 'STOP') context.stop();
      reader.state();
      return null;
    });
  }
  document.addEventListener('keydown', event => {
    if (!reader.pages.length) return;
    if (['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown', 'PageUp', 'PageDown', 'Home', 'End', 'Enter', ' '].includes(event.key)) {
      event.preventDefault();
      reader.key(event.key).catch(() => {});
    }
  });
  const events = globalThis.cast.framework.system.EventType ?? {};
  for (const name of ['SENDER_CONNECTED', 'SENDER_DISCONNECTED', 'SHUTDOWN']) {
    if (events[name]) context.addEventListener?.(events[name], event => console.log('[GlitchCast]', name, event.reason ?? '', event.senderId ?? '', player.getPlayerState?.()));
  }
  context.start({disableIdleTimeout: true, customNamespaces: {[namespace]: globalThis.cast.framework.system.MessageType.JSON}});
  return reader;
}

if (globalThis.document && globalThis.cast?.framework) {
  const context = globalThis.cast.framework.CastReceiverContext.getInstance();
  startCastReceiverGlitch(context, context.getPlayerManager(), document);
}
