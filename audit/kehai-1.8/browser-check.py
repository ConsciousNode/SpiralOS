import asyncio, sys, os
from playwright.async_api import async_playwright
root=sys.argv[1]
async def main():
    async with async_playwright() as p:
        b=await p.chromium.launch()
        for pg in ["index.html","hummingbird.html","tabcomp.html","triton/spiralos-triton.html"]:
            page=await b.new_page(); errs=[]
            page.on("pageerror", lambda e: errs.append(str(e)[:120]))
            page.on("console", lambda m: errs.append("console."+m.type+": "+m.text[:120]) if m.type=="error" else None)
            await page.goto("file://"+os.path.join(root,pg)); await page.wait_for_timeout(8000)
            await page.screenshot(path="/tmp/pw-"+pg.replace("/","_")+".png")
            print(pg, "errors:", len(errs), errs[:3])
        await b.close()
asyncio.run(main())
