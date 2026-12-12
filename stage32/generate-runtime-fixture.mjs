import {writeFileSync} from "node:fs";
import {compileDomainPolicy} from "./domain-policy.mjs";
const plan=compileDomainPolicy(["*.ru","*.su","*.рф","vk.com","*.yandex.net"],["private.ru","*.protected.yandex.net","chatgpt.com","vpn-fail.ru"]);
writeFileSync(new URL("./runtime/policy.json",import.meta.url),JSON.stringify(plan,null,2)+"\n");
