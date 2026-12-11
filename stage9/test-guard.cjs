const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const path = require("node:path");
const source = fs.readFileSync(path.join(__dirname, "preflight.js"), "utf8");
function run(opts = {}) {
    const calls = [];
    const context = {installer: {
        value(k) { return k === "RootDir" ? (opts.root === "" ? "" : "C:/") : "C:/Program Files/AmneziaVPN"; },
        fileExists(p) { return (opts.files || []).includes(p); },
        execute(exe, args) {
            calls.push([exe, args]);
            if (exe === "sc.exe") return ["", opts.service === args[1] ? 0 : opts.scCode ?? 1060];
            return [opts.process || "INFO: No tasks are running which match the specified criteria.", opts.taskCode ?? 0];
        }
    }};
    vm.createContext(context);
    vm.runInContext(source, context);
    context.enhancedPreflight(opts.checkTarget !== false);
    assert.equal(calls.length, 4);
}
run();
for (const opts of [
    {root:""}, {files:["C:/Program Files/AmneziaVPN"]},
    {files:["C:/Program Files (x86)/AmneziaVPN/maintenancetool.exe"]},
    {service:"AmneziaVPN-service"}, {service:"AmneziaWGTunnel$AmneziaVPN"},
    {scCode:5}, {scCode:1}, {taskCode:1},
    {process:'"AmneziaVPN.exe","123"'},
    {process:'"AMNEZIAVPN-SERVICE.EXE","123"'}
]) assert.throws(() => run(opts), /ENHANCED_PREFLIGHT_BLOCKED/);
run({checkTarget:false, files:["C:/Program Files/AmneziaVPN"]});
assert.throws(() => run({checkTarget:false,files:["C:/Program Files/AmneziaVPN/AmneziaVPN.exe"]}), /ENHANCED_PREFLIGHT_BLOCKED/);
console.log("12 negative and 2 positive preflight scenarios passed");
