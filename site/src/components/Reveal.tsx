'use client';

import { useEffect } from 'react';

/**
 * Entrances of the landing page (landing-motion.css). What leaves the screen
 * waits out of sight (`data-wait`) and plays again when it comes back, from
 * below on the way down and from above on the way up. What is on the screen
 * at the start stays as it is, and without JavaScript nothing is ever hidden.
 */
export function Reveal() {
  useEffect(() => {
    // Wider than the largest move of an entrance (100 px, and 18% of a card of 560 px).
    // With less, a card that starts to enter counts as gone, and starts again for ever.
    const leave = new IntersectionObserver(
      (entries) => {
        for (const { isIntersecting, target } of entries) {
          if (isIntersecting) continue;
          target.removeAttribute('data-enter');
          target.setAttribute('data-wait', '');
        }
      },
      { rootMargin: '220px 0px' },
    );
    // Wait until a thing is well inside, so its entrance is not over at the edge.
    const enter = new IntersectionObserver(
      (entries) => {
        for (const { isIntersecting, target, boundingClientRect } of entries) {
          if (!isIntersecting || !target.hasAttribute('data-wait')) continue;
          target.removeAttribute('data-wait');
          target.setAttribute('data-enter', boundingClientRect.top < window.innerHeight / 2 ? 'above' : 'below');
        }
      },
      { rootMargin: '0px 0px -14% 0px' },
    );
    for (const el of document.querySelectorAll('[data-reveal]')) {
      leave.observe(el);
      enter.observe(el);
    }
    return () => {
      leave.disconnect();
      enter.disconnect();
    };
  }, []);
  return null;
}
