// The keys and the right click the window takes from the browser.
(function () {
  document.addEventListener('contextmenu', function (e) {
    var t = e.target;
    if (t && (t.tagName === 'CANVAS' || (t.closest && t.closest('flutter-view, flt-glass-pane')))) {
      e.preventDefault();
    }
  });

  window.addEventListener('keydown', function (e) {
    var key = e.key || '';
    // AltGr types characters and reads as Ctrl+Alt on Windows
    var altGr = e.altKey || (e.getModifierState && e.getModifierState('AltGraph'));
    if (altGr) return;
    // without the window the browser keeps its own keys, so a page that did not start can be reloaded
    if (document.querySelector('flutter-view, flt-glass-pane') == null) return;
    if (document.body.hasAttribute('data-browser-keys')) return;

    // the command key as WindowKeys reads it: Cmd on macOS, Ctrl elsewhere
    var mac = /Mac|iPhone|iPad|iPod/.test(navigator.platform || '');
    var mod = mac ? e.metaKey : e.ctrlKey;
    var bare = !e.ctrlKey && !e.metaKey && !e.shiftKey;

    // Ctrl+F5 and Shift+F5 stay the reload of the browser, Ctrl with plus, minus and 0 its zoom
    if ((key === 'F5' && bare) || key === 'F3' || (mod && key.toLowerCase() === 'f')) {
      e.preventDefault();
    }
  });
})();
