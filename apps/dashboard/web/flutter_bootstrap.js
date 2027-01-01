{{flutter_js}}
{{flutter_build_config}}

(() => {
  // An older WebAssembly binary can keep the previous login flow alive for
  // an hour. Load the compiler's matching Wasm and JS runtime as a pair.
  const { builds, wasmHashes } = _flutter.buildConfig;
  for (const build of builds) {
    const hash = wasmHashes?.[build.mainWasmPath];
    if (hash && build.jsSupportRuntimePath) {
      build.mainWasmPath += "?v=" + hash;
      build.jsSupportRuntimePath += "?v=" + hash;
    }
  }

  const loader = document.getElementById("app-loader");
  let loaderHidden = false;

  function hideLoader() {
    if (!loader || loaderHidden) {
      return;
    }

    loaderHidden = true;
    loader.classList.add("is-hidden");
    window.setTimeout(() => {
      loader.remove();
    }, 220);
  }

  window.addEventListener("flutter-first-frame", hideLoader, { once: true });

  _flutter.loader.load({
    config: {
      wasmAllowList: { webkit: true, gecko: true },
    },
    serviceWorkerSettings: {
      serviceWorkerVersion: null,
    },
    onEntrypointLoaded: async function (engineInitializer) {
      const appRunner = await engineInitializer.initializeEngine();

      await appRunner.runApp();
      window.setTimeout(hideLoader, 1500);
    },
  });
})();
