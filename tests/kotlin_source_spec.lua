local kotlin_source = require("core.kotlin_source")

local lines = {
    "package app",
    "enum class Plan {",
    "    PRO,",
    "    BUSINESS(2);",
    "}",
    "class User(",
    "    var apiKey: String? = null,",
    ") {",
    "    val isAdmin = apiKey == null",
    "    fun <T> load(id: Int): T = TODO()",
    "    fun String.trimmed() = trim()",
    "}",
}

local function row(symbol)
    return (kotlin_source.locate(lines, { symbol })) + 1
end

describe("kotlin_source", function()
    it("parses class file uris", function()
        local uri = "jdt://contents/classes/com.app/User.kt?=proj/%5C/x%5C/classes%3Ccom.app%28User$Companion.class"
        assert.are.same({ package = "com.app", file = "User.kt", class = "Companion" }, kotlin_source.parse_uri(uri))
        assert.is_nil(kotlin_source.parse_uri("jdt://contents/a.jar/com.app/User.class?=x"))
        assert.is_nil(kotlin_source.parse_uri("file:///User.kt"))
    end)

    it("locates declarations", function()
        assert.are.equal(6, row("User"))
        assert.are.equal(7, row("getApiKey"))
        assert.are.equal(7, row("setApiKey"))
        assert.are.equal(9, row("isAdmin"))
        assert.are.equal(9, row("setAdmin"))
        assert.are.equal(10, row("load"))
        assert.are.equal(11, row("trimmed"))
        assert.are.equal(3, row("PRO"))
        assert.are.equal(4, row("BUSINESS"))
        assert.are.equal(1, row("missing"))
    end)
end)
