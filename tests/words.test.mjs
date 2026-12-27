// Every text the overview asks for is there.
import { test } from "node:test"
import assert from "node:assert"
import { readFileSync, readdirSync } from "node:fs"

const root = new URL("../", import.meta.url)
const words = JSON.parse(readFileSync(new URL("i18n/en.json", root), "utf8"))
const code = readdirSync(root).filter(f => f.endsWith(".qml")).map(f => readFileSync(new URL(f, root), "utf8")).join("\n")

test("every text asked for is there", () => {
  const asked = [...code.matchAll(/strings\.t\("([^"]+)"\)/g)].map(m => m[1])
  assert.ok(asked.length > 10)
  assert.deepStrictEqual(asked.filter(k => !(k in words)), [])
})

test("one or more that stay open: said with the name, or how many", () => {
  assert.match(words["stays"], /%1/)
  assert.match(words["stays.many"], /%1/)
  assert.ok(code.includes('strings.t("stays").arg(') && code.includes('strings.t("stays.many").arg('))
})
