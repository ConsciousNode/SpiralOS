import asyncio,os,sys
from playwright.async_api import async_playwright
pages=sys.argv[1:]
async def main():
  async with async_playwright() as p:
    b=await p.chromium.launch(executable_path='/usr/bin/google-chrome',args=['--no-sandbox','--allow-file-access-from-files'])
    for f in pages:
      pg=await b.new_page(viewport={'width':1280,'height':900})
      errs=[];pg.on('pageerror',lambda e,errs=errs:errs.append(str(e)[:200]));pg.on('console',lambda m,errs=errs:m.type=='error' and errs.append(m.text[:200]))
      await pg.goto('file://'+os.path.abspath(f));await pg.wait_for_timeout(25000)
      out='/tmp/rb19_'+os.path.basename(f)+'.png';await pg.screenshot(path=out)
      print(f,'errors:',len(errs),errs[:3]);await pg.close()
    await b.close()
asyncio.run(main())
