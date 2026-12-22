{{flutter_js}}
{{flutter_build_config}}

// Drop the pre-Flutter launch loader as soon as the engine paints its first
// frame, so it hands over to S-07 with no gap or extra jump.
window.addEventListener('flutter-first-frame', function () {
  var loader = document.getElementById('syncter-loader');
  if (loader) {
    loader.remove();
  }
});

_flutter.loader.load({
  config: {
    // Serve CanvasKit from this origin. The default gstatic CDN is blocked or
    // slow for some users and the app then hangs on a spinner.
    canvasKitBaseUrl: "canvaskit/",
  },
});
