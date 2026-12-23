local jdtls_kotlin = require("core.jdtls_kotlin")

local pom = [[
<plugin><artifactId>kotlin-maven-plugin</artifactId></plugin>
<plugin><artifactId>maven-compiler-plugin</artifactId><configuration><release>17</release></configuration></plugin>
]]

describe("jdtls_kotlin", function()
    it("detects the Kotlin Maven plugin", function()
        assert.is_true(jdtls_kotlin.uses_kotlin(pom))
        assert.is_false(jdtls_kotlin.uses_kotlin("<project/>"))
        assert.is_false(jdtls_kotlin.uses_kotlin(nil))
    end)

    it("reads the compiler release", function()
        assert.are.equal("17", jdtls_kotlin.java_release(pom))
        assert.is_nil(jdtls_kotlin.java_release("<project/>"))
    end)

    it("patches the classpath idempotently", function()
        local source = '<classpath>\n\t<classpathentry kind="con" path="org.eclipse.jdt.launching.JRE_CONTAINER/x/JavaSE-1.8"/>\n</classpath>\n'
        local once = jdtls_kotlin.patch_classpath(source, "/cache/app", { "/cache/app/one" }, "17")
        assert.is_truthy(once:find("JavaSE-17", 1, true))
        assert.is_truthy(once:find('kind="lib" path="/cache/app/one"', 1, true))
        assert.are.equal(once, jdtls_kotlin.patch_classpath(once, "/cache/app", { "/cache/app/one" }, "17"))
        local moved = jdtls_kotlin.patch_classpath(once, "/cache/app", { "/cache/app/two" }, "17")
        assert.is_nil(moved:find("/cache/app/one", 1, true))
    end)

    it("patches only the compiler level", function()
        local prefs = "a=1\norg.eclipse.jdt.core.compiler.compliance=1.8\norg.eclipse.jdt.core.compiler.source=1.8\n"
        assert.are.equal(
            "a=1\norg.eclipse.jdt.core.compiler.compliance=17\norg.eclipse.jdt.core.compiler.source=17\n",
            jdtls_kotlin.patch_prefs(prefs, "17")
        )
    end)
end)
