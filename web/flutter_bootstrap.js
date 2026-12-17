{{flutter_js}}
{{flutter_build_config}}

// Serve CanvasKit from the app itself so the converter also works offline.
_flutter.loader.load({
  config: { canvasKitBaseUrl: "canvaskit/" },
});
