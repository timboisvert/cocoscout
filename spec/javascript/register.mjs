// The app's scripts import each other by the names the import map gives
// them ("seat_designer/geometry/rows"). Node has no import map, so this
// points those names at the files. Used by `node --import` (see run.sh).
import { registerHooks } from "node:module"
import { pathToFileURL } from "node:url"
import path from "node:path"

const root = path.resolve(import.meta.dirname, "../../app/javascript")
const mapped = ["seat_designer/", "controllers/"]

registerHooks({
  resolve(specifier, context, nextResolve) {
    if (mapped.some((prefix) => specifier.startsWith(prefix))) {
      return { url: pathToFileURL(path.join(root, `${specifier}.js`)).href, format: "module", shortCircuit: true }
    }
    return nextResolve(specifier, context)
  }
})
