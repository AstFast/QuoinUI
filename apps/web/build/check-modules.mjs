import ts from "typescript";

// checkJs is still gradual; unresolved names and imports must fail every build during extraction.
const config = ts.readConfigFile("tsconfig.json", ts.sys.readFile);
if (config.error) throw new Error(ts.flattenDiagnosticMessageText(config.error.messageText, "\n"));
const parsed = ts.parseJsonConfigFileContent(config.config, ts.sys, ".");
const program = ts.createProgram(parsed.fileNames, { ...parsed.options, checkJs: true });
const wiring = new Set([2304, 2552, 18004, 2305, 2307, 2459, 2306, 2614]);
const diagnostics = ts.getPreEmitDiagnostics(program).filter((item) => wiring.has(item.code));
if (diagnostics.length) {
  console.error(ts.formatDiagnostics(diagnostics, { getCanonicalFileName: (file) => file, getCurrentDirectory: ts.sys.getCurrentDirectory, getNewLine: () => "\n" }));
  process.exit(1);
}
console.log("Module references and exports checked.");
