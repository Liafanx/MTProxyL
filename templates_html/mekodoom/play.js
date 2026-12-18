// MEKODOOM browser launcher for Dwasm. SPDX-License-Identifier: GPL-2.0-only
(() => {
  'use strict';
  const el = id => document.getElementById(id);
  const canvas = el('canvas');
  const touch = navigator.maxTouchPoints > 0 || matchMedia('(pointer:coarse)').matches;
  // SDL can capture all touches and reset pointer coordinates to zero.
  if (touch) canvas.requestPointerLock = undefined;
  const base = new URL('.',document.currentScript.src);
  const asset = file => new URL(file,base).href;
  const held = new Set();
  let active = false;
  function key(code, down) {
    if (held.has(code) === down) return;
    if (down) held.add(code);
    else held.delete(code);
    const keyCode = {ArrowLeft:37,ArrowRight:39,ArrowUp:38,ArrowDown:40,Space:32,ControlLeft:17,Escape:27,Enter:13}[code] || code.charCodeAt(code.length-1);
    canvas.dispatchEvent(new KeyboardEvent(down ? 'keydown' : 'keyup', {
      code, key:code.startsWith('Key') ? code.slice(3).toLowerCase() : code,
      keyCode, which:keyCode, bubbles:true, cancelable:true
    }));
  }
  function bind(node, move, release) {
    let owner;
    node.onpointerdown = e => {
      if (owner !== undefined) return;
      e.preventDefault();
      owner = e.pointerId;
      node.setPointerCapture(owner);
      move(e,true);
    };
    node.onpointermove = e => { if (owner === e.pointerId) move(e,false); };
    node.onlostpointercapture = node.onpointercancel = node.onpointerup = e => {
      if (owner !== e.pointerId) return;
      owner = undefined;
      release();
    };
  }
  document.querySelectorAll('[data-key]').forEach(node => {
    let timer;
    bind(node, () => {
      clearTimeout(timer);
      key(node.dataset.key,true);
    }, () => { timer = setTimeout(() => key(node.dataset.key,false),85); });
  });
  const stick = el('stick');
  function walk(x,y) {
    const radius = Math.max(1,Math.hypot(x,y));
    stick.firstElementChild.style.transform = 'translate('+(x/radius*60)+'%,'+(y/radius*60)+'%)';
    key('KeyW',y<-.24); key('KeyS',y>.24);
    key('KeyA',x<-.24); key('KeyD',x>.24);
  }
  bind(stick, e => {
    const r = stick.getBoundingClientRect();
    walk((e.clientX-r.left)*2/r.width-1,(e.clientY-r.top)*2/r.height-1);
  }, () => walk(0,0));
  let origin;
  function turn(dx) {
    key('ArrowRight',dx>8); key('ArrowLeft',dx< -8);
  }
  bind(el('aim'), (e,start) => {
    if (start) origin = e.clientX;
    turn(e.clientX-origin);
  }, () => turn(0));
  const unlock = () => document.exitPointerLock?.();
  function capture() {
    if (active && !touch && !el('break').open && !document.pointerLockElement) {
      canvas.requestPointerLock?.()?.catch(() => {});
    }
  }
  function pause() {
    if (!active || el('break').open) return;
    held.forEach(code => key(code,false));
    Module._JS_SetPaused(1);
    unlock();
    el('break').showModal();
  }
  el('pause').onclick = pause;
  el('break').onclose = () => {
    Module._JS_SetPaused(0);
    canvas.focus();
    capture();
  };
  el('leave').onclick = () => location.reload();
  document.addEventListener('visibilitychange', () => { if (document.hidden) pause(); });
  document.addEventListener('keydown', e => {
    if (el('break').open) {
      e.stopImmediatePropagation();
      if (e.key === 'Escape') { e.preventDefault(); el('break').close(); }
    } else if (active && e.code === 'KeyP' && !e.repeat) pause();
  }, true);
  el('screen').oncontextmenu = e => e.preventDefault();
  el('full').onclick = () => {
    if (document.fullscreenElement) document.exitFullscreen();
    else document.documentElement.requestFullscreen?.().catch(() => {});
  };
  if (!document.fullscreenEnabled) el('full').hidden = true;
  canvas.onclick = capture;
  el('help').onclick = () => el('guide').showModal();
  el('about').onclick = () => el('credits').showModal();

  function fail(message) {
    if (active) return;
    el('status').textContent = message;
    el('play').textContent = 'Повторить';
    el('play').onclick = () => location.reload();
    el('play').disabled = false;
  }
  async function load() {
    const parts = new Array(16);
    let next = 0, doneCount = 0;
    async function worker() {
      while (next < parts.length) {
        const part = next++;
        const url = asset('part'+String(part).padStart(2,'0'));
        for (let attempt=0; ; attempt++) {
          const aborter = new AbortController();
          const timer = setTimeout(() => aborter.abort(),30000);
          try {
            const response = await fetch(url,{signal:aborter.signal,cache:attempt ? 'reload' : 'force-cache'});
            if (!response.ok) throw new Error('HTTP '+response.status);
            parts[part] = await response.arrayBuffer();
            break;
          } catch (e) {
            if (attempt === 2) throw e;
          } finally {
            clearTimeout(timer);
          }
        }
        el('play').textContent = Math.floor(++doneCount*95/parts.length)+' %';
      }
    }
    await Promise.all([worker(),worker(),worker()]);
    const stream = new Blob(parts).stream().pipeThrough(new DecompressionStream('gzip'));
    const reader = stream.getReader();
    const bytes = new Uint8Array(31226013);
    let received = 0;
    for (;;) {
      const {done,value} = await reader.read();
      if (done) break;
      bytes.set(value,received);
      received += value.length;
      el('play').textContent = 95+Math.floor(received*5/bytes.length)+' %';
    }
    if (received !== bytes.length) throw new Error('Неполная загрузка');
    return bytes;
  }
  el('play').onclick = async () => {
    if (!window.DecompressionStream || !window.WebAssembly) {
      el('status').textContent = 'Обновите браузер для поддержки WebAssembly и gzip';
      return;
    }
    const level = document.querySelector('input[name=level]:checked').value === '2' ? '2' : '1';
    el('levels').disabled = true;
    el('play').disabled = true;
    el('play').textContent = '0 %';
    el('status').textContent = 'Загрузка первой кампании…';
    if (touch) document.documentElement.requestFullscreen?.().catch(() => {});
    try {
      const data = await load();
      el('status').textContent = 'Запуск движка…';
      const wad = data.subarray(0,28795076);
      const faces = mekoFaces(wad);
      // The three offsets follow the SHA-256 pinned WAD, WASM and Emscripten data files.
      window.Module = {
        canvas,
        arguments:['-iwad','freedoom1.wad','-file','meko.wad','-warp','1',level,'-skill','2','-width','960','-height','540'],
        wasmBinary:data.subarray(28795076,30754358),
        getPreloadedPackage:() => data.buffer.slice(30754358),
        onRuntimeInitialized() {
          FS.writeFile('/freedoom1.wad',wad);
          FS.writeFile('/meko.wad',faces);
        },
        hideConsole() {
          active = true;
          el('poster').hidden = true;
          el('screen').hidden = false;
          el('pad').hidden = !touch;
          canvas.focus();
        },
        captureMouse() {},
        softExit() { location.reload(); },
        onAbort() { fail('Не удалось запустить движок'); }
      };
      const engine = document.createElement('script');
      engine.src = asset('index.js');
      engine.onerror = () => fail('Не удалось загрузить движок');
      document.body.append(engine);
      setTimeout(() => fail('Движок не ответил. Повторите запуск'),30000);
    } catch (e) {
      console.error(e);
      fail('Не удалось загрузить игру. Проверьте соединение');
    }
  };
})();
