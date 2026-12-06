// Scrolls Steinra's main window, which the agent cannot click: `osascript -l JavaScript scripts/scroll.js <0…1>`
// (0 = top, 1 = bottom), outside the Claude Code sandbox, then `screencapture -o -l <id>` as usual. Sets the first
// scroll bar's AXValue through System Events (T79, 2026-11-27: the Health page's lower rows were seen this way).
function run(argv) {
  const to = Math.max(0, Math.min(1, parseFloat(argv[0] ?? '1')));
  const win = Application('System Events').processes.byName('Steinra').windows[0];
  const bar = win.entireContents().find(e => { try { return e.role() === 'AXScrollBar'; } catch (x) { return false; } });
  if (!bar) return 'no scroll bar';
  bar.value = to;
  return 'scrolled to ' + to;
}
