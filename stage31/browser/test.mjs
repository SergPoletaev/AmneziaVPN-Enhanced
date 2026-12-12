import assert from "node:assert/strict";
import {capturePage,normalizeHosts} from "./capture.mjs";
assert.deepEqual(normalizeHosts("ya.ru https://vk.com/ ya.ru"),["ya.ru","vk.com"]);
for(const s of ["http://ya.ru","https://ya.ru/private?token=secret","192.168.1.1","router.local","https://a:b@ya.ru","https://ya.ru:1234"])assert.throws(()=>normalizeHosts(s));
globalThis.location={href:"https://ya.ru/private?token=secret"};
globalThis.document={readyState:"complete",images:[{complete:true,naturalWidth:10},{complete:false,naturalWidth:0}]};
Object.defineProperty(globalThis,"performance",{configurable:true,value:{getEntriesByType:t=>t==="navigation"?[{loadEventEnd:120,domContentLoadedEventEnd:90,responseStatus:200}]:[{name:"https://yastatic.net/a?key=SECRET",initiatorType:"img",responseStatus:0,duration:23},{name:"https://yastatic.net/b",initiatorType:"img",responseStatus:403,duration:25},{name:"http://192.168.1.1/",initiatorType:"img",responseStatus:200,duration:4}]}});
const r=capturePage();assert.equal(r.site,"ya.ru");assert.equal(r.resources[0].status_unknown,1);assert.equal(r.resources[0].http_errors,1);assert.equal(r.hidden_resources,1);assert.equal(r.images.decoded,1);assert.ok(!JSON.stringify(r).includes("secret"));assert.ok(!JSON.stringify(r).includes("SECRET"));assert.ok(!JSON.stringify(r).includes("192.168"));console.log("Passive observation, status uncertainty and local redaction tests passed");
