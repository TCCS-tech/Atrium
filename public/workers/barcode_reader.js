// Loaded in the worker, or on demand for photo uploads and main-thread fallback.
let reader

export function loadReader(version) {
  if (reader?.version !== version) {
    const ready = initialize(version).catch(error => {
      if (reader?.ready === ready) reader = null
      throw error
    })
    reader = { version, ready }
  }
  return reader.ready
}

async function initialize(version) {
  const { prepareZXingModule, purgeZXingModule, readBarcodes } = await import(`../wasm/${version}/reader/index.js`)
  const overrides = { locateFile: path => `/wasm/${path}?v=${version}` }
  try {
    await prepareZXingModule({ overrides, fireImmediately: true })
    return readBarcodes
  } catch (error) {
    purgeZXingModule()
    throw error
  }
}
