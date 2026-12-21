/* AutoFrame site — small, dependency-free interactions. */
(() => {
  'use strict';

  const root = document.documentElement;
  const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  const $ = (sel, ctx = document) => ctx.querySelector(sel);
  const $$ = (sel, ctx = document) => Array.from(ctx.querySelectorAll(sel));

  /* ---------------------------------------------------------------------
     Theme toggle
     --------------------------------------------------------------------- */
  const themeBtn = $('[data-theme-toggle]');

  function applyThemeLabel() {
    if (!themeBtn) return;
    const dark = root.dataset.theme !== 'light';
    themeBtn.setAttribute('aria-label', dark ? 'Switch to light theme' : 'Switch to dark theme');
    themeBtn.title = dark ? 'Switch to light theme' : 'Switch to dark theme';
  }

  if (themeBtn) {
    applyThemeLabel();
    themeBtn.addEventListener('click', () => {
      root.dataset.theme = root.dataset.theme === 'light' ? 'dark' : 'light';
      try { localStorage.setItem('af-theme', root.dataset.theme); } catch (e) {}
      applyThemeLabel();
      document.dispatchEvent(new CustomEvent('af:themechange'));
    });
    const mq = window.matchMedia('(prefers-color-scheme: light)');
    const followSystem = (e) => {
      let stored = null;
      try { stored = localStorage.getItem('af-theme'); } catch (err) {}
      if (!stored) {
        root.dataset.theme = e.matches ? 'light' : 'dark';
        applyThemeLabel();
        document.dispatchEvent(new CustomEvent('af:themechange'));
      }
    };
    if (mq.addEventListener) mq.addEventListener('change', followSystem);
  }

  /* ---------------------------------------------------------------------
     Header: scrolled state, mobile nav, active link
     --------------------------------------------------------------------- */
  const header = $('[data-header]');
  const navToggle = $('[data-nav-toggle]');
  const navLinks = $$('.nav-links a');

  const onScrollHeader = () => {
    if (!header) return;
    header.classList.toggle('is-scrolled', window.scrollY > 8);
  };
  onScrollHeader();

  function closeNav() {
    if (!header) return;
    header.classList.remove('nav-open');
    if (navToggle) {
      navToggle.setAttribute('aria-expanded', 'false');
      navToggle.setAttribute('aria-label', 'Open menu');
    }
  }

  if (navToggle && header) {
    navToggle.addEventListener('click', () => {
      const open = header.classList.toggle('nav-open');
      navToggle.setAttribute('aria-expanded', String(open));
      navToggle.setAttribute('aria-label', open ? 'Close menu' : 'Open menu');
    });
    $$('.nav-links a').forEach((link) => link.addEventListener('click', closeNav));
    document.addEventListener('keydown', (e) => {
      if (e.key === 'Escape' && header.classList.contains('nav-open')) {
        closeNav();
        navToggle.focus();
      }
    });
    document.addEventListener('click', (e) => {
      if (!header.classList.contains('nav-open')) return;
      if (!header.contains(e.target)) closeNav();
    });
  }

  const sectionIds = navLinks
    .map((a) => (a.getAttribute('href') || '').replace(/^#/, ''))
    .filter(Boolean);
  const sections = sectionIds.map((id) => document.getElementById(id)).filter(Boolean);

  let ticking = false;
  function onScroll() {
    onScrollHeader();
    if (ticking) return;
    ticking = true;
    window.requestAnimationFrame(() => {
      ticking = false;
      let current = '';
      const line = (parseInt(getComputedStyle(root).getPropertyValue('--nav-h'), 10) || 68) + 130;
      for (const section of sections) {
        if (section.getBoundingClientRect().top <= line) current = section.id;
      }
      navLinks.forEach((a) => {
        const active = a.getAttribute('href') === '#' + current;
        a.classList.toggle('is-active', active);
        if (active) a.setAttribute('aria-current', 'location');
        else a.removeAttribute('aria-current');
      });
    });
  }
  window.addEventListener('scroll', onScroll, { passive: true });
  onScroll();

  /* ---------------------------------------------------------------------
     Reveal on scroll
     --------------------------------------------------------------------- */
  const revealEls = $$('.reveal');
  if ('IntersectionObserver' in window && !reduceMotion.matches) {
    const io = new IntersectionObserver((entries) => {
      for (const entry of entries) {
        if (entry.isIntersecting) {
          entry.target.classList.add('in-view');
          io.unobserve(entry.target);
        }
      }
    }, { rootMargin: '0px 0px -7% 0px', threshold: 0.08 });
    revealEls.forEach((el) => io.observe(el));
  } else {
    revealEls.forEach((el) => el.classList.add('in-view'));
  }

  /* ---------------------------------------------------------------------
     Copy buttons
     --------------------------------------------------------------------- */
  let liveRegion = null;
  function announce(text) {
    if (!liveRegion) {
      liveRegion = document.createElement('div');
      liveRegion.className = 'sr-only';
      liveRegion.setAttribute('aria-live', 'polite');
      document.body.appendChild(liveRegion);
    }
    liveRegion.textContent = '';
    window.setTimeout(() => { liveRegion.textContent = text; }, 30);
  }

  async function copyText(text) {
    if (navigator.clipboard && window.isSecureContext) {
      try { await navigator.clipboard.writeText(text); return true; } catch (e) {}
    }
    const ta = document.createElement('textarea');
    ta.value = text;
    ta.setAttribute('readonly', '');
    ta.style.position = 'fixed';
    ta.style.opacity = '0';
    document.body.appendChild(ta);
    ta.select();
    let ok = false;
    try { ok = document.execCommand('copy'); } catch (e) {}
    ta.remove();
    return ok;
  }

  $$('[data-copy]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const host = btn.closest('.code');
      const code = host ? $('pre code', host) : null;
      if (!code) return;
      const ok = await copyText(code.textContent.replace(/\s+$/, ''));
      if (!ok) { announce('Could not copy to clipboard'); return; }
      const label = $('span', btn);
      btn.classList.add('is-copied');
      if (label) label.textContent = 'Copied';
      announce('Copied to clipboard');
      window.setTimeout(() => {
        btn.classList.remove('is-copied');
        if (label) label.textContent = 'Copy';
      }, 1700);
    });
  });

  /* ---------------------------------------------------------------------
     Feature card pointer glow
     --------------------------------------------------------------------- */
  if (window.matchMedia('(hover: hover) and (pointer: fine)').matches) {
    $$('.feature-card').forEach((card) => {
      card.addEventListener('pointermove', (e) => {
        const r = card.getBoundingClientRect();
        card.style.setProperty('--mx', `${e.clientX - r.left}px`);
        card.style.setProperty('--my', `${e.clientY - r.top}px`);
      });
    });
  }

  /* ---------------------------------------------------------------------
     Aspect tabs
     --------------------------------------------------------------------- */
  const aspectTabs = $$('.aspect-tab');
  const aspectImgs = $$('[data-aspect-img]');
  const aspectPanel = $('#aspect-panel');
  const aspectDims = $('#aspect-dims');
  const aspectFlag = $('#aspect-flag');
  const aspectNote = $('#aspect-note');
  const aspectCmdFlag = $('#aspect-cmd-flag');
  const aspectCmdOut = $('#aspect-cmd-out');
  const aspectOutputs = { '16x9': 'wide.mp4', '4x5': 'portrait.mp4', '9x16': 'vertical.mp4', '1x1': 'square.mp4' };

  function activateAspect(tab, focus = false) {
    if (!tab) return;
    aspectTabs.forEach((t) => {
      const on = t === tab;
      t.classList.toggle('is-active', on);
      t.setAttribute('aria-selected', String(on));
      t.tabIndex = on ? 0 : -1;
    });
    const key = tab.dataset.aspect;
    aspectImgs.forEach((img) => img.classList.toggle('is-active', img.dataset.aspectImg === key));
    if (aspectPanel) aspectPanel.setAttribute('aria-labelledby', tab.id);
    if (aspectDims) aspectDims.textContent = tab.dataset.dim;
    if (aspectFlag) aspectFlag.textContent = `--aspect ${tab.dataset.flag}`;
    if (aspectCmdFlag) aspectCmdFlag.textContent = `--aspect ${tab.dataset.flag}`;
    if (aspectCmdOut) aspectCmdOut.textContent = aspectOutputs[key] || 'out.mp4';
    if (aspectNote) aspectNote.textContent = tab.dataset.note || '';
    if (focus) tab.focus();
  }

  aspectTabs.forEach((tab, index) => {
    tab.addEventListener('click', () => activateAspect(tab));
    tab.addEventListener('keydown', (e) => {
      let next = null;
      if (e.key === 'ArrowDown' || e.key === 'ArrowRight') next = aspectTabs[(index + 1) % aspectTabs.length];
      else if (e.key === 'ArrowUp' || e.key === 'ArrowLeft') next = aspectTabs[(index - 1 + aspectTabs.length) % aspectTabs.length];
      else if (e.key === 'Home') next = aspectTabs[0];
      else if (e.key === 'End') next = aspectTabs[aspectTabs.length - 1];
      if (next) {
        e.preventDefault();
        activateAspect(next, true);
      }
    });
  });

  /* ---------------------------------------------------------------------
     Demo video + camera chart
     Real data: dumped from the render of render/tools/make_demo.py
     (`--dump-camera`), 70 samples over 7.0 s.
     --------------------------------------------------------------------- */
  const video = $('#demo-video');
  const toggleBtn = $('#demo-toggle');
  const timeEl = $('#demo-time');
  const canvas = $('#camera-chart');
  const chips = $$('.chip[data-seek]');

  // [t, zoom] camera samples and the zoom plan from the demo's camera.json
  const SAMPLES = [
    [0.0, 1.0], [0.1, 1.0], [0.2, 1.0], [0.3, 1.0], [0.4, 1.0], [0.5, 1.002],
    [0.6, 1.332], [0.7, 1.665], [0.8, 1.848], [0.9, 1.935], [1.0, 1.973],
    [1.1, 1.989], [1.2, 1.995], [1.3, 1.998], [1.4, 1.999], [1.5, 2.0],
    [1.6, 2.0], [1.7, 2.0], [1.8, 2.0], [1.9, 2.0], [2.0, 2.0], [2.1, 2.0],
    [2.2, 2.0], [2.3, 2.0], [2.4, 2.0], [2.5, 2.0], [2.6, 2.0], [2.7, 1.685],
    [2.8, 1.346], [2.9, 1.157], [3.0, 1.068], [3.1, 1.145], [3.2, 1.515],
    [3.3, 1.77], [3.4, 1.899], [3.5, 1.957], [3.6, 1.982], [3.7, 1.993],
    [3.8, 1.997], [3.9, 1.999], [4.0, 2.0], [4.1, 2.0], [4.2, 2.0], [4.3, 2.0],
    [4.4, 2.0], [4.5, 2.0], [4.6, 2.0], [4.7, 1.685], [4.8, 1.346],
    [4.9, 1.157], [5.0, 1.068], [5.1, 1.16], [5.2, 1.53], [5.3, 1.778],
    [5.4, 1.902], [5.5, 1.958], [5.6, 1.983], [5.7, 1.993], [5.8, 1.997],
    [5.9, 1.999], [6.0, 2.0], [6.1, 2.0], [6.2, 2.0], [6.3, 2.0], [6.4, 2.0],
    [6.5, 2.0], [6.6, 2.0], [6.7, 2.0], [6.8, 2.0], [6.9, 2.0],
  ];
  const PLAN = [
    { t_in: 0.5, t_out: 2.6, kind: 'dwell' },
    { t_in: 3.05, t_out: 4.6, kind: 'click' },
    { t_in: 5.05, t_out: 7.0, kind: 'click' },
  ];
  const DURATION = 7.0;
  const Z_MIN = 0.95;
  const Z_MAX = 2.12;

  const chartColors = () => {
    const cs = getComputedStyle(root);
    return {
      accent: cs.getPropertyValue('--accent').trim() || '#8f90ff',
      accent2: cs.getPropertyValue('--accent-2').trim() || '#f472b6',
      grid: cs.getPropertyValue('--border').trim() || 'rgba(255,255,255,.09)',
      muted: cs.getPropertyValue('--muted').trim() || '#8d90a2',
      text: cs.getPropertyValue('--text').trim() || '#f5f5f8',
    };
  };

  function rgba(color, alpha) {
    const c = color.trim();
    if (c.startsWith('#')) {
      const hex = c.length === 4
        ? c.slice(1).split('').map((ch) => ch + ch).join('')
        : c.slice(1, 7);
      const n = parseInt(hex, 16);
      if (!Number.isNaN(n)) return `rgba(${(n >> 16) & 255}, ${(n >> 8) & 255}, ${n & 255}, ${alpha})`;
    }
    if (c.startsWith('rgb(')) return c.replace('rgb(', 'rgba(').replace(')', `, ${alpha})`);
    return c;
  }

  let chartGeom = null;

  function sizeChart() {
    if (!canvas) return;
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const cssW = canvas.clientWidth || 600;
    const cssH = canvas.clientHeight || 104;
    canvas.width = Math.round(cssW * dpr);
    canvas.height = Math.round(cssH * dpr);
    const ctx = canvas.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    const padL = 10;
    const padR = 10;
    const padT = 22;
    const padB = 18;
    chartGeom = { w: cssW, h: cssH, padL, padR, padT, padB };
  }

  const xFor = (t) => {
    const g = chartGeom;
    return g.padL + (Math.max(0, Math.min(DURATION, t)) / DURATION) * (g.w - g.padL - g.padR);
  };
  const yFor = (z) => {
    const g = chartGeom;
    return g.padT + ((Z_MAX - z) / (Z_MAX - Z_MIN)) * (g.h - g.padT - g.padB);
  };

  function drawChart() {
    if (!canvas || !chartGeom) return;
    const ctx = canvas.getContext('2d');
    const g = chartGeom;
    const col = chartColors();
    const current = video && Number.isFinite(video.currentTime) ? video.currentTime : 0;
    const plotBottom = g.h - g.padB;
    const baseY = yFor(1.0);

    ctx.clearRect(0, 0, g.w, g.h);

    // horizontal guide at 1× and 2×
    ctx.lineWidth = 1;
    ctx.strokeStyle = col.grid;
    ctx.setLineDash([3, 4]);
    for (const z of [1.0, 2.0]) {
      const y = Math.round(yFor(z)) + 0.5;
      ctx.beginPath();
      ctx.moveTo(g.padL, y);
      ctx.lineTo(g.w - g.padR, y);
      ctx.stroke();
    }
    ctx.setLineDash([]);

    // y labels
    ctx.font = '10px ui-monospace, "SF Mono", Menlo, monospace';
    ctx.fillStyle = col.muted;
    ctx.textAlign = 'left';
    ctx.textBaseline = 'middle';
    ctx.fillText('2×', g.padL + 1, yFor(2.0) - 1);

    // zoom bands for the planned zooms
    for (const z of PLAN) {
      const x0 = xFor(z.t_in);
      const x1 = xFor(z.t_out);
      const c = z.kind === 'click' ? col.accent2 : col.accent;
      const top = g.padT - 16;
      const height = plotBottom - top + 4;
      ctx.fillStyle = rgba(c, 0.085);
      ctx.beginPath();
      if (ctx.roundRect) ctx.roundRect(x0, top, Math.max(3, x1 - x0), height, 6);
      else ctx.rect(x0, top, Math.max(3, x1 - x0), height);
      ctx.fill();

      // label
      const label = z.kind.toUpperCase();
      ctx.font = '600 9px ui-monospace, "SF Mono", Menlo, monospace';
      const tw = ctx.measureText(label).width;
      const span = x1 - x0;
      const lx = x0 + Math.max(8, (span - tw) / 2);
      ctx.fillStyle = rgba(c, 0.95);
      ctx.textAlign = 'left';
      ctx.textBaseline = 'alphabetic';
      if (span > tw + 14) ctx.fillText(label, lx, top + 13);
      else {
        ctx.save();
        ctx.translate(x0 + 2, top - 4);
        ctx.fillText(label, 0, 0);
        ctx.restore();
      }
      ctx.fillStyle = rgba(c, 0.55);
      ctx.fillRect(x0, plotBottom + 2, Math.max(3, span), 2);
    }

    // area under the camera curve
    const grad = ctx.createLinearGradient(0, g.padT, 0, plotBottom);
    grad.addColorStop(0, rgba(col.accent, 0.34));
    grad.addColorStop(1, rgba(col.accent, 0.02));
    ctx.beginPath();
    SAMPLES.forEach(([t, z], i) => {
      const x = xFor(t);
      const y = yFor(z);
      if (i === 0) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
    });
    ctx.lineTo(xFor(DURATION), plotBottom);
    ctx.lineTo(xFor(0), plotBottom);
    ctx.closePath();
    ctx.fillStyle = grad;
    ctx.fill();

    // curve
    ctx.beginPath();
    SAMPLES.forEach(([t, z], i) => {
      const x = xFor(t);
      const y = yFor(z);
      if (i === 0) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
    });
    ctx.lineWidth = 2;
    ctx.lineJoin = 'round';
    ctx.lineCap = 'round';
    ctx.strokeStyle = col.accent;
    ctx.stroke();

    // baseline
    ctx.beginPath();
    ctx.moveTo(g.padL, plotBottom + 0.5);
    ctx.lineTo(g.w - g.padR, plotBottom + 0.5);
    ctx.strokeStyle = col.grid;
    ctx.lineWidth = 1;
    ctx.stroke();

    // playhead
    const px = xFor(current);
    ctx.beginPath();
    ctx.moveTo(px, g.padT - 14);
    ctx.lineTo(px, plotBottom);
    ctx.strokeStyle = rgba(col.text, 0.45);
    ctx.lineWidth = 1;
    ctx.stroke();

    // dot on the curve at the current time (interpolated)
    let zNow = 1;
    for (let i = 0; i < SAMPLES.length - 1; i++) {
      const [t0, z0] = SAMPLES[i];
      const [t1, z1] = SAMPLES[i + 1];
      if (current >= t0 && current <= t1) {
        const k = t1 === t0 ? 0 : (current - t0) / (t1 - t0);
        zNow = z0 + (z1 - z0) * k;
        break;
      }
      if (current > t1) zNow = z1;
    }
    const py = yFor(zNow);
    ctx.beginPath();
    ctx.arc(px, py, 4, 0, Math.PI * 2);
    ctx.fillStyle = col.accent;
    ctx.fill();
    ctx.lineWidth = 2;
    ctx.strokeStyle = col.text;
    ctx.stroke();

    // keep baseY referenced for future extensions (no-op guard for linters)
    void baseY;
  }

  const fmtTime = (s) => {
    const safe = Math.max(0, Number.isFinite(s) ? s : 0);
    const m = Math.floor(safe / 60);
    const sec = Math.floor(safe % 60);
    return `${m}:${String(sec).padStart(2, '0')}`;
  };

  function updateTime() {
    if (!video || !timeEl) return;
    const dur = Number.isFinite(video.duration) && video.duration > 0 ? video.duration : DURATION;
    timeEl.textContent = `${fmtTime(video.currentTime)} / ${fmtTime(dur)}`;
  }

  function updateChips() {
    if (!video) return;
    const t = video.currentTime;
    chips.forEach((chip, i) => {
      const plan = PLAN[i];
      const on = plan && t >= plan.t_in - 0.06 && t <= plan.t_out;
      chip.classList.toggle('is-current', Boolean(on));
      if (on) chip.setAttribute('aria-current', 'true');
      else chip.removeAttribute('aria-current');
    });
  }

  function setPlayingUI() {
    if (!video || !toggleBtn) return;
    const paused = video.paused;
    toggleBtn.classList.toggle('is-paused', paused);
    toggleBtn.setAttribute('aria-pressed', String(!paused));
    toggleBtn.setAttribute('aria-label', paused ? 'Play demo' : 'Pause demo');
  }

  let rafId = null;
  function tick() {
    drawChart();
    updateTime();
    updateChips();
    if (video && !video.paused) rafId = window.requestAnimationFrame(tick);
    else rafId = null;
  }
  function startTicking() {
    if (rafId == null) rafId = window.requestAnimationFrame(tick);
  }

  if (video) {
    if (reduceMotion.matches) {
      video.pause();
    }

    video.addEventListener('play', () => { setPlayingUI(); startTicking(); });
    video.addEventListener('pause', () => { setPlayingUI(); drawChart(); updateTime(); });
    video.addEventListener('seeked', () => { drawChart(); updateTime(); updateChips(); });
    video.addEventListener('timeupdate', () => { if (video.paused) { drawChart(); updateTime(); updateChips(); } });
    video.addEventListener('loadedmetadata', () => { updateTime(); drawChart(); setPlayingUI(); });

    if (toggleBtn) {
      toggleBtn.addEventListener('click', () => {
        if (video.paused) video.play().catch(() => {});
        else video.pause();
      });
    }

    const stage = $('.demo-stage');
    if (stage) {
      stage.addEventListener('click', () => {
        if (video.paused) video.play().catch(() => {});
        else video.pause();
      });
    }

    chips.forEach((chip) => {
      chip.addEventListener('click', () => {
        const t = parseFloat(chip.dataset.seek || '0');
        try { video.currentTime = t; } catch (e) {}
        video.play().catch(() => {});
        drawChart();
      });
    });

    if (canvas) {
      sizeChart();
      drawChart();
      setPlayingUI();
      updateTime();
      updateChips();

      const wrap = canvas.closest('.chart-wrap') || canvas;
      wrap.addEventListener('pointerdown', (e) => {
        if (!chartGeom) return;
        const rect = canvas.getBoundingClientRect();
        const g = chartGeom;
        const frac = (e.clientX - rect.left - g.padL) / Math.max(1, rect.width - g.padL - g.padR);
        const t = Math.max(0, Math.min(DURATION, frac * DURATION));
        try { video.currentTime = t; } catch (err) {}
        drawChart();
        updateChips();
      });

      if ('ResizeObserver' in window) {
        const ro = new ResizeObserver(() => { sizeChart(); drawChart(); });
        ro.observe(canvas);
      } else {
        window.addEventListener('resize', () => { sizeChart(); drawChart(); });
      }
      window.addEventListener('load', () => { sizeChart(); drawChart(); updateTime(); });
    }

    document.addEventListener('af:themechange', () => drawChart());
  }
})();
