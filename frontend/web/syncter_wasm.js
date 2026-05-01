(function () {
    let loadPromise;
    const browserUploadEntries = new Map();
    const browserUploadSessions = new Map();

    function normalizeUploadToken(token) {
        return String(token || '').trim();
    }

    function getBrowserUploadEntry(token) {
        const normalizedToken = normalizeUploadToken(token);
        if (!normalizedToken) {
            throw new Error('A browser upload token is required.');
        }

        const entry = browserUploadEntries.get(normalizedToken);
        if (!entry || !(entry.file instanceof Blob)) {
            throw new Error('Selected browser file is no longer available.');
        }
        return entry;
    }

    function retainBrowserUploadEntry(token, file) {
        const normalizedToken = normalizeUploadToken(token);
        if (!normalizedToken) {
            throw new Error('A browser upload token is required.');
        }

        let entry = browserUploadEntries.get(normalizedToken);
        if (!entry) {
            entry = { file: null, refCount: 0 };
            browserUploadEntries.set(normalizedToken, entry);
        }

        if (file instanceof Blob) {
            entry.file = file;
        }

        entry.refCount += 1;
        return entry;
    }

    function releaseBrowserUploadEntry(token) {
        const normalizedToken = normalizeUploadToken(token);
        if (!normalizedToken) {
            return;
        }

        const entry = browserUploadEntries.get(normalizedToken);
        if (!entry) {
            return;
        }

        entry.refCount -= 1;
        if (entry.refCount <= 0) {
            browserUploadEntries.delete(normalizedToken);
        }
    }

    function normalizeTokenList(tokens) {
        if (!Array.isArray(tokens)) {
            return [];
        }

        return tokens
            .map(normalizeUploadToken)
            .filter((token, index, values) => token && values.indexOf(token) === index);
    }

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
        const url = 'syncter_ffi.wasm';

        if (typeof WebAssembly.instantiateStreaming === 'function') {
            try {
                return await WebAssembly.instantiateStreaming(fetch(url), go.importObject);
            } catch (error) {
                console.warn('[syncter wasm] instantiateStreaming failed, falling back to ArrayBuffer', error);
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
                    console.error('[syncter wasm] runtime terminated', error);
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

    window.syncterWasm = {
        async call(method, payloadJson = '') {
            const api = await ensureLoaded();
            return api.invoke(method, payloadJson || '');
        },
    };

    window.syncterBrowserUploads = {
        register(token, file) {
            retainBrowserUploadEntry(token, file);
        },

        release(token) {
            releaseBrowserUploadEntry(token);
        },

        releaseMany(tokens) {
            for (const token of normalizeTokenList(tokens)) {
                releaseBrowserUploadEntry(token);
            }
        },

        pinSession(sessionId, tokens) {
            const normalizedSessionId = String(sessionId || '').trim();
            if (!normalizedSessionId) {
                throw new Error('A browser upload session ID is required.');
            }

            if (browserUploadSessions.has(normalizedSessionId)) {
                throw new Error('Browser upload session is already pinned.');
            }

            const normalizedTokens = normalizeTokenList(tokens);
            for (const token of normalizedTokens) {
                retainBrowserUploadEntry(token);
            }
            browserUploadSessions.set(normalizedSessionId, normalizedTokens);
        },

        releaseSession(sessionId) {
            const normalizedSessionId = String(sessionId || '').trim();
            if (!normalizedSessionId) {
                return;
            }

            const tokens = browserUploadSessions.get(normalizedSessionId);
            if (!tokens) {
                return;
            }

            browserUploadSessions.delete(normalizedSessionId);
            for (const token of tokens) {
                releaseBrowserUploadEntry(token);
            }
        },

        async readChunk(token, offset, length) {
            const entry = getBrowserUploadEntry(token);
            const normalizedOffset = Math.max(0, Number(offset) || 0);
            const normalizedLength = Math.max(0, Number(length) || 0);

            if (normalizedLength === 0 || normalizedOffset >= entry.file.size) {
                return new Uint8Array(0);
            }

            const end = Math.min(entry.file.size, normalizedOffset + normalizedLength);
            const buffer = await entry.file.slice(normalizedOffset, end).arrayBuffer();
            return new Uint8Array(buffer);
        },
    };
})();