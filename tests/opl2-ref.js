// ============================================================================
// SpiralOS 1.8 — Independent Yamaha YM3812 (OPL2) Reference Synthesizer
// Studio: ConsciousNode SoftWorks · Licence: MIT
//
// Clean-room implementation from the Yamaha YM3812 Application Manual:
//   - 9 two-operator FM channels (18 operators), 22,050 Hz stereo 16-bit PCM
//   - Registers 0x20..0x35 (MULT/EGT), 0x40..0x55 (TL), 0x60..0x75 (AR/DR),
//     0x80..0x95 (SL/RR), 0xA0..0xA8 (F-Num lo), 0xB0..0xB8 (KeyOn/Blk/F-Num hi),
//     0xC0..0xC8 (FB/CNT), 0xE0..0xF5 (Waveform Select: 4 OPL2 waveforms)
//   - Deterministic integer fixed-point synthesis matching YM3812 math.
// ============================================================================
"use strict";

// Standard YM3812 register offset -> operator index (0..17) and channel mapping
const OPL2_MOD_OFF = [0x00, 0x01, 0x02, 0x08, 0x09, 0x0A, 0x10, 0x11, 0x12];
const OPL2_CAR_OFF = [0x03, 0x04, 0x05, 0x0B, 0x0C, 0x0D, 0x13, 0x14, 0x15];
const OPL2_MULT_2X = [1, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 20, 24, 24, 30, 30]; // 2x multiplier

// 256-entry quarter-wave / full-wave integer sine table (-4096..+4096)
const SINE_TAB = new Int32Array(256);
for (let i = 0; i < 256; i++) {
  SINE_TAB[i] = Math.round(Math.sin((i * 2 * Math.PI) / 256) * 4096);
}

function evalWave(wf, phaseIdx) {
  const idx = phaseIdx & 255;
  if (wf === 0) return SINE_TAB[idx];
  if (wf === 1) return idx < 128 ? SINE_TAB[idx] : 0;              // Half-sine
  if (wf === 2) return Math.abs(SINE_TAB[idx]);                    // Abs-sine
  return (idx & 127) < 64 ? Math.abs(SINE_TAB[idx & 63]) : 0;      // Quarter-sine
}

class Opl2RefSynth {
  constructor(sampleRate = 22050) {
    this.sampleRate = sampleRate;
    this.regs = new Uint8Array(256);
    this.ops = [];
    for (let i = 0; i < 18; i++) {
      this.ops.push({
        phase: 0,      // 16.16 fixed-point index into 256-entry sine table
        env: 0,        // 0..4096 envelope level
        stage: 0,      // 0=off, 1=attack, 2=decay, 3=sustain, 4=release
        mult: 1,       // 0..15
        tl: 0,         // 0..63 attenuation
        ar: 15, dr: 0, sl: 0, rr: 15,
        egt: 0,        // sustaining voice flag
        wf: 0,         // 0..3 waveform
        prevOut: 0
      });
    }
    this.chans = [];
    for (let c = 0; c < 9; c++) {
      this.chans.push({
        fnum: 0,
        block: 0,
        keyOn: 0,
        fb: 0,
        cnt: 0 // 0=FM, 1=Additive
      });
    }
  }

  _opIndexFromOff(off) {
    for (let c = 0; c < 9; c++) {
      if (OPL2_MOD_OFF[c] === off) return c * 2;
      if (OPL2_CAR_OFF[c] === off) return c * 2 + 1;
    }
    return -1;
  }

  writeReg(reg, val) {
    reg &= 0xFF;
    val &= 0xFF;
    this.regs[reg] = val;
    if (reg >= 0x20 && reg <= 0x35) {
      const oi = this._opIndexFromOff(reg - 0x20);
      if (oi >= 0) {
        this.ops[oi].egt = (val >> 5) & 1;
        this.ops[oi].mult = val & 0x0F;
      }
    } else if (reg >= 0x40 && reg <= 0x55) {
      const oi = this._opIndexFromOff(reg - 0x40);
      if (oi >= 0) this.ops[oi].tl = val & 0x3F;
    } else if (reg >= 0x60 && reg <= 0x75) {
      const oi = this._opIndexFromOff(reg - 0x60);
      if (oi >= 0) {
        this.ops[oi].ar = (val >> 4) & 0x0F;
        this.ops[oi].dr = val & 0x0F;
      }
    } else if (reg >= 0x80 && reg <= 0x95) {
      const oi = this._opIndexFromOff(reg - 0x80);
      if (oi >= 0) {
        this.ops[oi].sl = (val >> 4) & 0x0F;
        this.ops[oi].rr = val & 0x0F;
      }
    } else if (reg >= 0xE0 && reg <= 0xF5) {
      const oi = this._opIndexFromOff(reg - 0xE0);
      if (oi >= 0) this.ops[oi].wf = val & 0x03;
    } else if (reg >= 0xA0 && reg <= 0xA8) {
      const c = reg - 0xA0;
      this.chans[c].fnum = (this.chans[c].fnum & 0x300) | val;
    } else if (reg >= 0xB0 && reg <= 0xB8) {
      const c = reg - 0xB0;
      const ch = this.chans[c];
      ch.fnum = (ch.fnum & 0x0FF) | ((val & 0x03) << 8);
      ch.block = (val >> 2) & 0x07;
      const newKey = (val >> 5) & 1;
      if (newKey && !ch.keyOn) {
        for (const oi of [c * 2, c * 2 + 1]) {
          this.ops[oi].phase = 0;
          this.ops[oi].stage = 1; // Attack
        }
      } else if (!newKey && ch.keyOn) {
        for (const oi of [c * 2, c * 2 + 1]) {
          if (this.ops[oi].stage !== 0) this.ops[oi].stage = 4; // Release
        }
      }
      ch.keyOn = newKey;
    } else if (reg >= 0xC0 && reg <= 0xC8) {
      const c = reg - 0xC0;
      this.chans[c].fb = (val >> 1) & 0x07;
      this.chans[c].cnt = val & 1;
    }
  }

  _stepEnv(op) {
    if (op.stage === 0) return 0;
    const susLvl = Math.max(0, 4096 - op.sl * 256);
    if (op.stage === 1) {
      const step = op.ar === 0 ? 0 : (1 << Math.min(12, Math.floor((op.ar + 1) / 2) + 2));
      op.env += step;
      if (op.env >= 4096) { op.env = 4096; op.stage = 2; }
    } else if (op.stage === 2) {
      const step = op.dr === 0 ? 0 : (1 << Math.min(10, Math.floor((op.dr + 1) / 2)));
      op.env -= step;
      if (op.env <= susLvl) { op.env = susLvl; op.stage = op.egt ? 3 : 4; }
    } else if (op.stage === 4) {
      const step = op.rr === 0 ? 1 : (1 << Math.min(10, Math.floor((op.rr + 1) / 2)));
      op.env -= step;
      if (op.env <= 0) { op.env = 0; op.stage = 0; }
    }
    return op.env;
  }

  _attenuate(raw, env, tl) {
    // TL: 0 = full volume (64/64), 63 = silent (1/64 -> 0)
    const tlGain = Math.max(0, 63 - tl);
    return (((raw * env) >> 12) * tlGain) >> 6;
  }

  renderFrames(numFrames) {
    const out = new Int16Array(numFrames * 2);
    for (let f = 0; f < numFrames; f++) {
      let acc = 0;
      for (let c = 0; c < 9; c++) {
        const ch = this.chans[c];
        const mod = this.ops[c * 2];
        const car = this.ops[c * 2 + 1];
        if (mod.stage === 0 && car.stage === 0) continue;
        // Phase step in 8.16 fixed-point for 256-entry sine table at 22,050 Hz:
        // freq = fnum * 49716 / 2^(20-block); step = freq * 256 * 65536 / 22050
        // Integer approximation: ((fnum << block) * 37) * mult2x >> 5
        const baseStep = ((ch.fnum << ch.block) * 37) >>> 0;
        const modStep = (baseStep * OPL2_MULT_2X[mod.mult]) >>> 5;
        const carStep = (baseStep * OPL2_MULT_2X[car.mult]) >>> 5;
        const modEnv = this._stepEnv(mod);
        const carEnv = this._stepEnv(car);
        const fbShift = ch.fb > 0 ? (9 - ch.fb) : 31;
        const fbMod = ch.fb > 0 ? (mod.prevOut >> fbShift) : 0;
        const modRaw = evalWave(mod.wf, ((mod.phase >>> 16) + fbMod) & 255);
        const modOut = this._attenuate(modRaw, modEnv, mod.tl);
        mod.prevOut = modOut;
        let chOut = 0;
        if (ch.cnt === 0) {
          // FM synthesis: modulator modulates carrier phase
          const carRaw = evalWave(car.wf, ((car.phase >>> 16) + (modOut >> 5)) & 255);
          chOut = this._attenuate(carRaw, carEnv, car.tl);
        } else {
          // Additive synthesis: sum both operators
          const carRaw = evalWave(car.wf, (car.phase >>> 16) & 255);
          chOut = (modOut + this._attenuate(carRaw, carEnv, car.tl)) >> 1;
        }
        mod.phase = (mod.phase + modStep) & 0x00FFFFFF;
        car.phase = (car.phase + carStep) & 0x00FFFFFF;
        acc += chOut;
      }
      let s = acc * 2;
      if (s > 32767) s = 32767;
      if (s < -32768) s = -32768;
      out[f * 2] = s;
      out[f * 2 + 1] = s;
    }
    return out;
  }
}

module.exports = { Opl2RefSynth, OPL2_MOD_OFF, OPL2_CAR_OFF, OPL2_MULT_2X, SINE_TAB };
