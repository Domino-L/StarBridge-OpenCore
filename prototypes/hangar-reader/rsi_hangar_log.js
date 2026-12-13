// Supported callback: {success: true, data: {pagecount, html}}.
function startRsiHangarLog(page, marker) {
  const months = 'Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split(' ');
  const result = {status: 'incomplete', pagesRead: 0, entries: []};
  let pending = true;
  let timer;
  let size = 0;
  let matched = false;
  const deadline = performance.now() + 60000;
  const timeout = setTimeout(() => stop('incomplete'), 60000);
  const read = (cancel = false, snapshot = false) => {
    if (cancel) stop('incomplete');
    if (!pending && globalThis.__starBridgeHangarLog === read) delete globalThis.__starBridgeHangarLog;
    return pending && !snapshot ? null : result;
  };
  globalThis.__starBridgeHangarLog = read;

  function stop(status) {
    if (!pending) return;
    pending = false;
    result.status = status;
    clearTimeout(timer);
    clearTimeout(timeout);
  }
  function title(raw) {
    const cleaned = raw.replace(/[\p{Cc}\p{Cf}]/gu, '').trim();
    if (/[@$]|\b(?:order|value|receipt)\b|[0-9]{8,}|\b\d{1,2}:\d{2}\b/i.test(cleaned)) return null;
    return cleaned.slice(0, 256).replace(/[\ud800-\udbff]$/, '').trim() || null;
  }
  function parse(text, position) {
    // Observed on the real page: "Nov 22 2026, 3:15 pm" (no comma after the day); also accept "Nov 22, 2026".
    const header = /^([A-Z][a-z]{2}) (\d{1,2}),? (\d{4}), (?:1[0-2]|[1-9]):[0-5]\d (?:am|pm) - (.+)$/.exec(text);
    if (!header) return null;
    // A recognized action owns the boundary: never look for a pledge ID in its body.
    const body = header[4];
    const boundary = / - (Created by |Upgrade applied: |Consumed by |Reclaimed by |Claimed as a gift by |Gifted to )/.exec(body);
    const row = boundary
      ? /^(.+) #(\d{8,9})$/.exec(body.slice(0, boundary.index))
      : /^(.+?) #(\d{8,9}) - (.+)$/.exec(body);
    if (!row || (!boundary && [...body.matchAll(/#\d{8,9}(?!\d)/g)].length !== 1)) return null;
    const separator = boundary ? row[1].indexOf(' - ') : -1;
    const label = separator < 0 ? '' : row[1].slice(0, separator);
    const category = separator < 0 ? 'none' : label === 'Standalone Ships' ? 'ship' :
      /Package/i.test(label) ? 'package' : 'other';
    const itemText = separator < 0 ? row[1] : row[1].slice(separator + 3);
    const month = months.indexOf(header[1]) + 1;
    const day = Number(header[2]);
    const year = Number(header[3]);
    const date = new Date(Date.UTC(year, month - 1, day));
    if (!month || year < 2011 || date.getUTCDate() !== day || date.getUTCMonth() + 1 !== month) return null;
    const occurredOn = header[3] + '-' + String(month).padStart(2, '0') + '-' + String(day).padStart(2, '0');
    const actionText = boundary ? body.slice(boundary.index + 3) : '';
    const entry = {pledgeKey: row[2], action: 'unknown', occurredOn, page, position, category};
    if (actionText.startsWith('Consumed by ')) return {action: 'consumed', occurredOn};
    if (actionText.startsWith('Created by ')) entry.action = 'created';
    else if (actionText.startsWith('Claimed as a gift by ')) entry.action = 'giftClaimed';
    else if (actionText.startsWith('Reclaimed by ')) entry.action = 'reclaimed';
    else if (actionText.startsWith('Gifted to ')) entry.action = 'gifted';
    else if (actionText.startsWith('Upgrade applied: ')) {
      // The real page appends a currency word after the amount ("$1.00 USD").
      const upgrade = /^Upgrade applied: #\d+ Upgrade - (.+), new value: \$\d+(?:,\d{3})*(?:\.\d+)?(?: [A-Z]{3})?$/.exec(actionText);
      if (!upgrade) return null;
      const names = upgrade[1];
      const split = names.indexOf(' to ');
      if (split >= 0 && split === names.lastIndexOf(' to ')) {
        const fromTitle = title(names.slice(0, split));
        const toTitle = title(names.slice(split + 4));
        if (fromTitle && toTitle) Object.assign(entry, {action: 'upgraded', fromTitle, toTitle});
      }
    }
    if ((category === 'ship' || category === 'package') &&
        (entry.action === 'reclaimed' || entry.action === 'gifted')) {
      const itemTitle = title(itemText);
      if (itemTitle) entry.itemTitle = itemTitle;
    }
    return entry;
  }
  function blocked() {
    const controls = document.querySelectorAll(
      'input[type="password"], iframe[src*="captcha"], .g-recaptcha, .h-captcha, [data-sitekey]');
    return [...controls].some(control => control.getClientRects().length > 0);
  }
  function receive(reply) {
    if (!pending) return;
    if (performance.now() >= deadline || blocked() || reply?.success !== true) return stop('incomplete');
    const data = reply.data;
    const count = data?.pagecount;
    if (!Number.isInteger(count) || count < 0 || count > 10000 ||
        typeof data.html !== 'string' || data.html.length > 512 * 1024 ||
        (result.pageCount !== undefined && result.pageCount !== count)) return stop('unsupported');
    // Template contents are inert, including scripts, images and event handlers.
    const template = document.createElement('template');
    template.innerHTML = data.html;
    const rows = [...template.content.querySelectorAll('div.pledge-log-entry')];
    if (rows.length > 500 || (!rows.length &&
        (!(count === 0 || page > count) || !template.content.querySelector('.pledge-log-rows'))) ||
        (rows.length && page > count)) return stop('unsupported');
    result.pageCount = count;
    let recognized = 0;
    let reachedOlderDate = false;
    for (const [position, row] of rows.entries()) {
      const paragraphs = row.querySelectorAll(':scope > p');
      const entry = paragraphs.length === 1
        ? parse(paragraphs[0].textContent.replace(/\s+/g, ' ').trim(), position) : null;
      if (entry === null) {
        result.unrecognized = Math.min(500, (result.unrecognized ?? 0) + 1);
        continue;
      }
      recognized++;
      if (matched && entry.occurredOn < marker.occurredOn) {
        reachedOlderDate = true;
        break;
      }
      if (entry.action === 'consumed') continue;
      if (marker && entry.action !== 'unknown' && entry.pledgeKey === marker.pledgeKey &&
          entry.action === marker.action && entry.occurredOn === marker.occurredOn) matched = true;
      size += JSON.stringify(entry).length * 6;
      if (size > 480 * 1024) return stop('incomplete');
      result.entries.push(entry);
      if (!result.oldestOn || entry.occurredOn < result.oldestOn) result.oldestOn = entry.occurredOn;
    }
    if (rows.length && !recognized) return stop('unsupported');
    if (page <= count) result.pagesRead++;
    if (reachedOlderDate || page >= count) return stop('complete');
    if (result.pagesRead === 20) return stop('incomplete');
    page++;
    timer = setTimeout(request, 1000);
  }
  function request() {
    if (!pending) return;
    if (performance.now() >= deadline || blocked()) return stop('incomplete');
    const account = globalThis.RSI?.Api?.Account;
    if (typeof account?.pledgeLog !== 'function') return stop('unsupported');
    let answered = false;
    try {
      account.pledgeLog(reply => {
        if (answered) return;
        answered = true;
        try { receive(reply); } catch (_) { stop('unsupported'); }
      }, {page});
    } catch (_) {
      stop('incomplete');
    }
  }
  request();
  return read();
}
