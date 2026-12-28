const {chromium}=require(process.env.PLAYWRIGHT_MODULE || "playwright");
(async()=>{
const url=process.env.QILIU_NOTIFY_TEST_URL; if(!url)throw Error("Set QILIU_NOTIFY_TEST_URL to the test HTTPS URL");
const browser=await chromium.launch({...(process.env.CHROMIUM_EXECUTABLE?{executablePath:process.env.CHROMIUM_EXECUTABLE}:{}),headless:true,args:["--no-sandbox"]});
const page=await browser.newPage({viewport:{width:390,height:844},deviceScaleFactor:2});
const errors=[];page.on("pageerror",e=>errors.push(e.message));
await page.goto(url,{waitUntil:"networkidle"});
if(!await page.locator("#install").isVisible())throw Error("Install guidance missing");
if(await page.evaluate(()=>document.documentElement.scrollWidth>innerWidth))throw Error("Overflow");

const ctx=await browser.newContext({viewport:{width:390,height:844}});
const paired=await ctx.newPage();
await paired.addInitScript(()=>{
 Object.defineProperty(navigator,"standalone",{value:true});
 const fakePush={subscribe:async()=>({toJSON:()=>({endpoint:"https://web.push.apple.com/test",keys:{}})})};
 Object.defineProperty(navigator,"serviceWorker",{value:{register:async()=>({}),ready:Promise.resolve({pushManager:fakePush})}});
 Object.defineProperty(window,"PushManager",{value:function(){}});
});
let active=false,push=false,synced=false;
await paired.route("**/qiliu-notify/api/**",async route=>{
 const p=new URL(route.request().url()).pathname.split("/").pop();
 if(p==="pair"){active=true;return route.fulfill({json:{paired:true}})}
 if(p==="push"){push=true;return route.fulfill({json:{}})}
 if(p==="native-link")return route.fulfill({json:{code:"A".repeat(32)}});
 if(p==="test")return route.fulfill({json:{accepted:true}});
 if(!active)return route.fulfill({status:401,json:{error:"尚未配对"}});
 return route.fulfill({json:{enabled:true,pushReady:push,nativePaired:synced,lastSync:synced?9:0,publicKey:"AAAA",rooms:synced?[{title:"风彩丶",known:1,last_ok:Math.floor(Date.now()/1000)},{title:"主播B",known:0,last_ok:Math.floor(Date.now()/1000)}]:[]}});
});
await paired.goto(url,{waitUntil:"networkidle"});
await paired.locator("#code").fill("TESTPAIRCODE");
await paired.locator("#pairForm button").click();
await paired.locator("#enable").waitFor({state:"visible"});
if(await paired.locator("#count").textContent()!=="未同步")throw Error("Unsynced count incorrectly shown");
await paired.locator("#connectNative").click();
await paired.locator("#nativeLink").waitFor({state:"visible"});
if(!(await paired.locator("#nativeLink").getAttribute("href")).startsWith("qiliu://pair?code="))throw Error("Native pairing link missing");
synced=true;await paired.reload({waitUntil:"networkidle"});await paired.locator("#count").waitFor({state:"visible"});
if(await paired.locator("#count").textContent()!=="2 位")throw Error("Wrong synchronized count");
await paired.locator("#enable").click();
await paired.locator("#test").waitFor({state:"visible"});
await paired.locator("#test").click();
await paired.waitForFunction(()=>document.querySelector("#message").textContent.includes("接受测试请求"));
if(!await paired.locator("#watchList").textContent().then(x=>x.includes("风彩丶")))throw Error("Subscription missing");
if(await paired.evaluate(()=>document.documentElement.scrollWidth>innerWidth))throw Error("Overflow");

if(errors.length)throw Error(errors.join(";"));
await browser.close();console.log("PWA install guide, pairing, mock subscription and mock test push passed (390px).");
})().catch(e=>{console.error(e);process.exit(1)});
