-- The test tree: which test the cursor is in, and what "run this" means.
--
-- Fifty-two adapters hand in a FLAT list of positions and this module links it into a tree and
-- answers the two questions the keymaps ask: the innermost test under the cursor, and the subtree
-- an id runs. Both have an edge that is easy to get wrong — a test nested in a namespace must win
-- over the namespace, and a position whose parent is not in the map must become a root rather than
-- disappearing, because a discovery that returns only a file's inner positions is legitimate.

local position = require("lvim-test.position")

--- A position, with a 0-based end-exclusive range.
---@param opts table
---@return table
local function pos(opts)
    return {
        id = opts.id,
        path = opts.path or "/project/spec/thing_spec.lua",
        kind = opts.kind or "test",
        name = opts.name or opts.id,
        parent = opts.parent,
        range = opts.range,
    }
end

--- A map keyed by id from a list of positions.
---@param list table[]
---@return table<string, table>
local function map_of(list)
    local m = {}
    for _, p in ipairs(list) do
        m[p.id] = p
    end
    return m
end

describe("lvim-test.position.id")

it("builds a child id under its parent", function()
    local file = "/project/spec/thing_spec.lua"
    local id = position.id(file, "describes something")
    truthy(vim.startswith(id, file), "the child id must carry its parent: " .. id)
    truthy(id ~= file, "and add to it")
    eq(position.id(file, "a"), position.id(file, "a"), "the same input gives the same id")
    truthy(position.id(file, "a") ~= position.id(file, "b"), "different names, different ids")
end)

describe("lvim-test.position.link")

it("fills each parent's children from the parent links", function()
    local file = "/f.lua"
    local m = map_of({
        pos({ id = file, kind = "file", path = file, range = { 0, 0, 20, 0 } }),
        pos({ id = file .. "::outer", kind = "namespace", parent = file, path = file, range = { 1, 0, 10, 0 } }),
        pos({ id = file .. "::outer::one", parent = file .. "::outer", path = file, range = { 2, 0, 4, 0 } }),
    })
    position.link(m)
    eq({ file .. "::outer" }, m[file].children)
    eq({ file .. "::outer::one" }, m[file .. "::outer"].children)
    eq({}, m[file .. "::outer::one"].children, "a leaf has an empty child list, not nil")
end)

it("puts children in source order, whatever order they arrived in", function()
    local file = "/f.lua"
    local m = map_of({
        pos({ id = file, kind = "file", path = file, range = { 0, 0, 20, 0 } }),
        pos({ id = file .. "::third", parent = file, path = file, range = { 9, 0, 10, 0 } }),
        pos({ id = file .. "::first", parent = file, path = file, range = { 1, 0, 2, 0 } }),
        pos({ id = file .. "::second", parent = file, path = file, range = { 5, 0, 6, 0 } }),
    })
    position.link(m)
    eq({ file .. "::first", file .. "::second", file .. "::third" }, m[file].children)
end)

it("makes a position whose parent is absent a root instead of losing it", function()
    local m = map_of({
        pos({ id = "/f.lua::orphan", parent = "/f.lua", path = "/f.lua", range = { 1, 0, 2, 0 } }),
    })
    position.link(m)
    eq(nil, m["/f.lua::orphan"].parent, "the dangling link is dropped")
    truthy(m["/f.lua::orphan"] ~= nil, "and the position itself is kept")
end)

describe("lvim-test.position.nearest")

local FILE = "/project/spec/a_spec.lua"
local TREE = map_of({
    pos({ id = FILE, kind = "file", path = FILE, range = { 0, 0, 30, 0 } }),
    pos({ id = FILE .. "::ns", kind = "namespace", path = FILE, range = { 1, 0, 20, 0 } }),
    pos({ id = FILE .. "::ns::inner", kind = "test", path = FILE, range = { 5, 2, 8, 5 } }),
    pos({ id = FILE .. "::outside", kind = "test", path = FILE, range = { 22, 0, 25, 0 } }),
})

it("prefers the innermost position, so a test beats its namespace", function()
    eq(FILE .. "::ns::inner", position.nearest(TREE, FILE, 6, 0).id)
end)

it("falls back to the namespace where no test contains the cursor", function()
    eq(FILE .. "::ns", position.nearest(TREE, FILE, 2, 0).id)
end)

it("never answers with the FILE position", function()
    -- A file is not something the "run nearest" keymap should resolve to.
    local got = position.nearest(TREE, FILE, 28, 0)
    eq(nil, got, "got " .. vim.inspect(got and got.id))
end)

it("respects the range's bounds", function()
    eq(FILE .. "::ns::inner", position.nearest(TREE, FILE, 5, 2).id, "the first column of the range")
    eq(FILE .. "::ns", position.nearest(TREE, FILE, 5, 1).id, "one column before it is not inside")
end)

it("ignores positions from another file", function()
    eq(nil, position.nearest(TREE, "/project/spec/other_spec.lua", 6, 0))
end)

it("says nothing when the cursor is in nothing", function()
    eq(nil, position.nearest({}, FILE, 1, 1))
end)

describe("lvim-test.position.subtree")

it("collects an id and everything under it", function()
    local file = "/f.lua"
    local m = map_of({
        pos({ id = file, kind = "file", path = file, range = { 0, 0, 20, 0 } }),
        pos({ id = file .. "::ns", kind = "namespace", parent = file, path = file, range = { 1, 0, 10, 0 } }),
        pos({ id = file .. "::ns::a", parent = file .. "::ns", path = file, range = { 2, 0, 3, 0 } }),
        pos({ id = file .. "::ns::b", parent = file .. "::ns", path = file, range = { 4, 0, 5, 0 } }),
        pos({ id = file .. "::loner", parent = file, path = file, range = { 12, 0, 13, 0 } }),
    })
    position.link(m)
    local ids = position.subtree(m, file .. "::ns")
    table.sort(ids)
    eq({ file .. "::ns", file .. "::ns::a", file .. "::ns::b" }, ids, "the namespace and its two tests, and nothing else")
end)

it("collects a leaf as itself", function()
    local file = "/f.lua"
    local m = map_of({ pos({ id = file .. "::only", path = file, range = { 1, 0, 2, 0 } }) })
    position.link(m)
    eq({ file .. "::only" }, position.subtree(m, file .. "::only"))
end)

it("answers for an id nobody has", function()
    local got = position.subtree({}, "/nope::nope")
    truthy(type(got) == "table", "must answer with a table: " .. vim.inspect(got))
end)
