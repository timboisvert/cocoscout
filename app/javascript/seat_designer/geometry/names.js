// Row and table names: "A".."Z", then "AA", "AB"...; a name that ends in a
// number counts up ("T1", "T2"...).

function next(label) {
  const chars = label.split("")
  for (let i = chars.length - 1; i >= 0; i--) {
    const c = chars[i]
    if (c === "Z") { chars[i] = "A"; continue }
    if (c === "z") { chars[i] = "a"; continue }
    chars[i] = String.fromCharCode(c.charCodeAt(0) + 1)
    return chars.join("")
  }
  return (label[0] === "z" ? "a" : "A") + chars.join("")
}

export function nameAt(first, offset) {
  const digits = first.match(/\d+$/)
  if (digits) return first.slice(0, digits.index) + (parseInt(digits[0], 10) + offset)
  let label = first
  for (let i = 0; i < offset; i++) label = next(label)
  return label
}

// The names of `count` rows, front row first. Letters can leave out I and
// O (they read as 1 and 0 on a ticket), and can run from the back of the
// house forward, so that row A is the last row.
export function rowNames(count, { first = "A", skip = false, fromBack = false } = {}) {
  const names = []
  const leaveOut = skip && !/\d$/.test(first)
  for (let offset = 0; names.length < count; offset++) {
    const name = nameAt(first, offset)
    if (!(leaveOut && /[IO]/i.test(name))) names.push(name)
  }
  return fromBack ? names.reverse() : names
}

// Rows in the order every map reads them: shorter names first, then by name.
export function byName(a, b) {
  return a.length - b.length || (a < b ? -1 : a > b ? 1 : 0)
}
