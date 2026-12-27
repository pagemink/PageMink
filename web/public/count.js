// Anonymous daily totals for pagemink.com: how often the pages are opened, and in how many visits a book
// was converted. The request holds only that one word: no book, name or ID, and nothing is saved here.
// Copies of PageMink on other addresses send nothing, and neither do browsers that ask not to be tracked.
const sent = new Set();
export function count(what) {
  if (location.hostname !== "pagemink.com" || navigator.globalPrivacyControl || navigator.doNotTrack === "1" || sent.has(what)) return;
  sent.add(what);
  fetch("/count/" + what, { cache: "no-store", credentials: "omit", keepalive: true }).catch(() => {});
}
