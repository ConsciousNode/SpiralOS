// AUDIT-ONLY (Kehai): strict-BIOS boot of a given tree's image; report frames presented and pixels over time.
"use strict";
const ROOT=process.argv[2];const path=require("path");const fs=require("fs");
const {loadEmulators}=require(path.join(ROOT,"tests/harness.js"));loadEmulators();
const img=new Uint8Array(fs.readFileSync(path.join(ROOT,"spiralos.img")));
const pc=new globalThis.HummingbirdPC({ramSizeMB:16,strictBios:true});pc.loadFloppyImage(img);
const vmBase=0x200000;
for(let g=1;g<=2400;g++){pc.cpu.runSteps(250000);pc.checkRuntimeMilestones();
 if(g%300===0){const f=pc.vga.renderFrame();let n=0;for(let i=0;i<f.rgba.length;i++)if((f.rgba[i]&0xFFFFFF)!==0)n++;
 console.log(`steps=${g*250000} frames=${pc.ramView.getInt32(vmBase+0x0FFD04,true)} magic=${pc.ramView.getUint32(vmBase+0x0FFD00,true).toString(16)} bpp=${pc.vga.bpp} nonblack=${n} halted=${pc.cpu.halted}`);}}
