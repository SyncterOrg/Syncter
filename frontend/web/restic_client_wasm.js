(function () {
    let loadPromise;

    function waitForWasmApi() {
        return new Promise((resolve, reject) => {
            const startedAt = Date.now();

            function check() {
                if (window.resticWasm && typeof window.resticWasm.invoke === 'function') {
                    resolve(window.resticWasm);
                    return;
                }

                if (Date.now() - startedAt > 15000) {
                    reject(new Error('Timed out waiting for the Go wasm API to initialize.'));
                    return;
                }

                requestAnimationFrame(check);
            }

            check();
        });
    }

    async function instantiateModule(go) {
        const url = 'restic_client_ffi.wasm';

        if (typeof WebAssembly.instantiateStreaming === 'function') {
            try {
                return await WebAssembly.instantiateStreaming(fetch(url), go.importObject);
            } catch (error) {
                console.warn('[restic wasm] instantiateStreaming failed, falling back to ArrayBuffer', error);
            }
        }

        const response = await fetch(url);
        if (!response.ok) {
            throw new Error('Failed to fetch ' + url + ': ' + response.status + ' ' + response.statusText);
        }
        const bytes = await response.arrayBuffer();
        return WebAssembly.instantiate(bytes, go.importObject);
    }

    async function ensureLoaded() {
        if (window.resticWasm && typeof window.resticWasm.invoke === 'function') {
            return window.resticWasm;
        }

        if (!loadPromise) {
            loadPromise = (async () => {
                if (typeof Go !== 'function') {
                    throw new Error('wasm_exec.js did not load.');
                }

                const go = new Go();
                const result = await instantiateModule(go);
                Promise.resolve(go.run(result.instance)).catch((error) => {
                    console.error('[restic wasm] runtime terminated', error);
                    loadPromise = null;
                });

                return waitForWasmApi();
            })().catch((error) => {
                loadPromise = null;
                throw error;
            });
        }

        return loadPromise;
    }

    window.resticClientWasm = {
        async call(method, payloadJson = '') {
            const api = await ensureLoaded();
            return api.invoke(method, payloadJson || '');
        },
    };
})();