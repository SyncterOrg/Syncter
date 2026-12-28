'use client';

import { useEffect } from 'react';

/** How softly a scene follows the scroll, in ms. It smooths the steps of a mouse wheel. */
const TRAIL = 120;

const clamp = (n: number) => Math.min(1, Math.max(0, n));

/**
 * Scenes follow the scroll, down and up. Each `data-scene` gets `--p`, 0 to 1 while
 * it comes in, and `--out`, 0 to 1 while it leaves at the top. A `pinned` scene runs
 * while its `.pin` is held on the screen, and the scenes in it then follow it. A
 * scene never moves itself, only what is in it: its place on the page is measured.
 */
function playScenes() {
  const scenes = Array.from(document.querySelectorAll<HTMLElement>('[data-scene]'), (el) => ({
    el,
    pin: el.dataset.scene === 'pinned' ? el.querySelector<HTMLElement>(':scope > .pin') : null,
    holder: el.parentElement?.closest<HTMLElement>('[data-scene]'),
    held: false,
    follows: false,
    start: 0,
    length: 1,
    end: 0,
    p: NaN,
    out: NaN,
  }));
  let frame = 0;
  let last = 0;

  const draw = (now: number) => {
    const pull = 1 - Math.exp((last - now) / TRAIL);
    last = now;
    frame = 0;
    for (const scene of scenes) {
      if (scene.follows) continue;
      for (const [key, name, goal] of [
        ['p', '--p', clamp((scrollY - scene.start) / scene.length)],
        ['out', '--out', clamp(1 - (scene.end - scrollY) / (innerHeight * 0.35))],
      ] as const) {
        const value = scene[key];
        if (value === goal) continue;
        const near = Number.isNaN(value) || Math.abs(goal - value) < 0.0005;
        scene[key] = near ? goal : value + (goal - value) * pull;
        scene.el.style.setProperty(name, scene[key].toFixed(4));
        if (!near) frame ||= requestAnimationFrame(draw);
      }
      scene.el.toggleAttribute('data-late', scene.p > 0.5);
    }
  };
  const start = () => {
    if (frame) return;
    last = performance.now();
    frame = requestAnimationFrame(draw);
  };

  const measure = () => {
    const vh = innerHeight;
    const bottom = document.documentElement.scrollHeight - vh;
    for (const { el, pin } of scenes) if (pin) el.style.setProperty('--box', `${pin.offsetHeight}px`);
    for (const scene of scenes) {
      const { el, pin, holder } = scene;
      const rect = el.getBoundingClientRect();
      const top = rect.top + scrollY;
      const room = pin ? rect.height - pin.offsetHeight : 0;
      scene.held = room > 1;
      scene.follows = scenes.some((other) => other.el === holder && other.held);
      if (scene.follows) {
        el.style.removeProperty('--p');
        el.style.removeProperty('--out');
        scene.p = scene.out = NaN;
      } else if (pin && scene.held) {
        // It starts a little before the box is held: half a screen, or at the top of the page.
        const lead = Math.min(top, vh / 2);
        scene.start = top - parseFloat(getComputedStyle(pin).top) - lead;
        scene.length = room + lead;
      } else if (el.dataset.scene === 'stack') {
        scene.start = top - 84;
        scene.length = rect.height - (el.lastElementChild as HTMLElement).offsetHeight;
      } else {
        scene.start = top - vh;
        scene.length = Math.min(0.42 * vh + 0.4 * rect.height, 0.8 * vh, bottom - scene.start);
      }
      scene.end = top + rect.height;
    }
    start();
  };

  const sizes = new ResizeObserver(measure);
  sizes.observe(document.body);
  addEventListener('resize', measure);
  addEventListener('scroll', start, { passive: true });
  return () => {
    sizes.disconnect();
    removeEventListener('resize', measure);
    removeEventListener('scroll', start);
    cancelAnimationFrame(frame);
  };
}

/**
 * Text and pictures (`data-reveal`) play an entrance when they come into view. What
 * leaves the screen waits out of sight (`data-wait`) and plays again when it comes
 * back: from below on the way down, from above on the way up.
 */
function playReveals() {
  // Wider than the move of an entrance: a thing that enters is not a thing that leaves.
  const leave = new IntersectionObserver(
    (entries) => {
      for (const { isIntersecting, target } of entries) {
        if (isIntersecting) continue;
        target.removeAttribute('data-enter');
        target.setAttribute('data-wait', '');
      }
    },
    { rootMargin: '160px 0px' },
  );
  const enter = new IntersectionObserver(
    (entries) => {
      for (const { isIntersecting, target, boundingClientRect } of entries) {
        if (!isIntersecting || !target.hasAttribute('data-wait')) continue;
        target.removeAttribute('data-wait');
        target.setAttribute('data-enter', boundingClientRect.top < innerHeight / 2 ? 'above' : 'below');
      }
    },
    { rootMargin: '0px 0px -10% 0px' },
  );
  for (const el of document.querySelectorAll('[data-reveal]')) {
    leave.observe(el);
    enter.observe(el);
  }
  return () => {
    leave.disconnect();
    enter.disconnect();
  };
}

/** Starts the motion of the landing page. landing-motion.css says how it looks. */
export function Motion() {
  useEffect(() => {
    if (matchMedia('(prefers-reduced-motion: reduce)').matches) return;
    const stops = [playScenes(), playReveals()];
    return () => stops.forEach((stop) => stop());
  }, []);
  return null;
}
