{{flutter_js}}
{{flutter_build_config}}

_flutter.loader.load({
  config: {
    // Serve CanvasKit from this origin. The default gstatic CDN is blocked or
    // slow for some users and the app then hangs on a spinner.
    canvasKitBaseUrl: "canvaskit/",
  },
});
