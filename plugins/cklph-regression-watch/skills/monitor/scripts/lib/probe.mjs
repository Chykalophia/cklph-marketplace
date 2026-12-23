// probe.mjs — capture a structured signal snapshot of one URL.
// Signals are the ground truth Regression Watch diffs against a baseline. No opinion here, just facts.

const ANALYTICS = [
  { key: 'ga4', re: /google-analytics\.com\/g\/collect|googletagmanager\.com\/gtag\/js|\/gtag\/js/i },
  { key: 'gtm', re: /googletagmanager\.com\/gtm\.js/i },
];

/** Throws on a mask selector the browser cannot parse: skipped, it would leave its region unmasked. */
export async function checkMasks(page, masks) {
  for (const sel of masks) {
    try {
      await page.locator(sel).count();
    } catch (e) {
      throw new Error(`visual.masks: ${JSON.stringify(sel)} is not a valid selector (${String(e.message).split('\n')[0]})`);
    }
  }
}

export async function probeUrl(page, url, { masks = [], screenshotPath = null } = {}) {
  const requests = [];
  const onReq = (r) => requests.push(r.url());
  page.on('request', onReq);
  const consoleErrors = [];
  const onConsole = (m) => { if (m.type() === 'error') consoleErrors.push(m.text()); };
  page.on('console', onConsole);

  let status = null, finalUrl = url, redirected = false, error = null;
  try {
    const resp = await page.goto(url, { waitUntil: 'load', timeout: 30000 });
    await page.waitForTimeout(1200); // let late-loading tags fire
    status = resp ? resp.status() : null;
    finalUrl = page.url();
    redirected = finalUrl !== url;
  } catch (e) {
    error = String(e && e.message ? e.message : e);
  }

  const dom = await page.evaluate(() => {
    const q = (s) => document.querySelector(s);
    return {
      title: document.title || null,
      metaDescription: q('meta[name="description"]')?.getAttribute('content') || null,
      canonical: q('link[rel="canonical"]')?.getAttribute('href') || null,
      robots: q('meta[name="robots"]')?.getAttribute('content') || null,
      h1s: Array.from(document.querySelectorAll('h1')).map((h) => (h.textContent || '').trim()),
      jsonLdCount: document.querySelectorAll('script[type="application/ld+json"]').length,
      scripts: Array.from(document.querySelectorAll('script[src]')).map((s) => s.src),
    };
  }).catch(() => ({ title: null, metaDescription: null, canonical: null, robots: null, h1s: [], jsonLdCount: 0, scripts: [] }));

  // analytics: network requests (production truth) OR script src in DOM (offline/fixture fallback)
  const haystack = requests.concat(dom.scripts);
  const analytics = {};
  for (const a of ANALYTICS) analytics[a.key] = haystack.some((u) => a.re.test(u));

  // resolve mask rectangles by selector so visual diff can ignore dynamic regions
  const maskBoxes = [];
  for (const sel of error ? [] : masks) {
    // all() does not wait, so a selector this page lacks costs nothing. An element that goes away
    // after it would make boundingBox wait 30 seconds without its own limit.
    for (const el of await page.locator(sel).all().catch(() => [])) {
      const box = await el.boundingBox({ timeout: 1000 }).catch(() => null);
      if (box) maskBoxes.push({ sel, x: box.x, y: box.y, width: box.width, height: box.height });
    }
  }

  let shot = null;
  if (screenshotPath && !error) {
    shot = await page.screenshot({ path: screenshotPath, fullPage: true }).then(() => screenshotPath, () => null);
  }

  page.off('request', onReq);
  page.off('console', onConsole);

  return {
    url, status, finalUrl, redirected, error,
    title: dom.title, metaDescription: dom.metaDescription, canonical: dom.canonical,
    robots: dom.robots, h1Count: dom.h1s.length, h1: dom.h1s[0] || null,
    jsonLdCount: dom.jsonLdCount, analytics, requestCount: requests.length,
    consoleErrors: consoleErrors.length,
    screenshotPath: shot, // null when the screenshot failed: evaluate reports it on re-check, capture.mjs fails on it
    maskBoxes,
  };
}
