import { configDefaults, defineConfig } from "vitest/config";

export default defineConfig({
  test: {
    // linked-docs/ is the linked docs repository submodule (#3355, #3417): Vitest never collects its files.
    exclude: [...configDefaults.exclude, "linked-docs/**"],
    coverage: {
      provider: "v8",
      reporter: ["text", "lcov"],
    },
  },
});
