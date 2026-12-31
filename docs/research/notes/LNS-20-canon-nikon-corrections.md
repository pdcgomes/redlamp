# LNS-20: the lens corrections Canon and Nikon write into their raws

**Date:** 31 December 2026. **For:** #558 (Canon) and #576 (Nikon Z 8, NIKKOR Z 24-120mm f/4 S). **Status:** Nikon Z is built, at process 22, and its model is checked against a Z 8's own JPEG (below). Canon is research only: nothing is built or checked on a file.

## Summary

- **Nikon Z: built.** Distortion, vignetting, lateral chromatic aberration and the optical centre, with the signs and the radius's unit confirmed on real files.
- **Canon's R cameras: distortion and vignetting look feasible**, as sampled curves, but the packet comes in four layouts, the curves' radius unit isn't stated, and the chromatic aberration isn't decoded. More work and more risk than Nikon.
- **Canon's DSLRs and Nikon's F-mount DSLRs:** nothing found that could be relied on. They stay with lens profiles (LNS-04, LNS-14 to LNS-17).
- **It needs a new process version** (22), since photos already edited would render differently. That is the owner's call.
- **Decided on 31 December 2026:** Nikon Z first, at process 22, and Canon in a later version with a process of its own.

## Source and licence

The layouts come from the comments and tag tables of ExifTool's `Canon.pm` and `Nikon.pm` (version 4.62 of the Nikon module), read on GitHub on 31 December 2026. ExifTool is under Perl's terms (GPL or Artistic), so it is used as documentation only: offsets and meanings are facts, and the reader must be Redlamp's own code. None of its code goes into Redlamp.

## Nikon Z

`NEFInfo`, tag 0xC7D5 in the NEF's SubIFD1, holds numbered blocks. All coefficients are signed rationals, stored from the highest power down.

| Block | What it holds | Where |
| --- | --- | --- |
| 0x05 distortion | x⁴, x³ and x² terms; a scale for the shot | 0x14, 0x1C, 0x24; 0x40 |
| 0x05 switch | 0 no lens, 1 on (optional), 2 off, 3 on (required) | byte 4 |
| 0x06 vignetting | x⁸, x⁶, x⁴ and x² terms; constant 1; the strength the camera applied | 0x14, 0x24, 0x34, 0x44; 0x60 |
| 0x07 fringes | red x³, x², constant; blue x³, x², constant, each relative to green | 0x14, 0x1C, 0x2C; 0x38, 0x40, 0x50 |
| 0x08 optical centre | x and y offset in pixels, from the stabiliser's position | 0x04, 0x0C |

- **Scale.** ExifTool records that Adobe's DNG Converter writes the constant term as 1 / (1 + value).
- **Unit.** Blocks 0x05 and 0x07 carry a constant of 21.6 mm, which is full frame's half-diagonal, and the coefficients rescale with crop modes. So x is the radius over the half-diagonal of the frame in use. Confirmed below.
- **Centre.** 0.5 + x / width and 0.5 + y / height. Handheld shots reach about ±100 pixels, so leaving it out would show.
- **Vignetting.** The full polynomial corrects all the falloff; the camera's JPEG applies only the stated strength (about 0.16 to 0.40 at Normal). Redlamp takes the full correction, as it does from Sony's tags and from lens profiles; the Vignetting amount turns it down.
- **Fit with Redlamp.** `LensCorrection` already holds a centre, a scale per colour and a gain, tabulated over the radius. Nothing in the kernel changes.

`DistortionInfo2` (maker note 0x0053) is a longer form of the distortion block with three sets of coefficients. What separates the sets isn't documented, so 0xC7D5 is the one to read.

## Nikon, checked on real files

The files are in "Test files for Nikon NEF distorted image #4389" (Zenodo record 17914642, CC BY 4.0): two Z 8 raws of a NIKKOR Z 28-400mm f/4-8 VR at 28 mm, one of them High Efficiency, both with the camera's correction on, and four Z 7II raws whose blocks say no lens was attached. `research/lens-corrections/lns-20/` has the scripts.

- **Direction, scale and unit** (`score.py`). 1,258 points matched between the uncorrected raw and the camera's JPEG. *Recorded = x(1 + d₂x² + d₃x³ + d₄x⁴), x = r/(1 + s)*, in half-diagonals of the raw image, leaves 0.884 px with nothing fitted and a zoom of 1.00000. The best free radial fit leaves 0.87 and no correction 8.9. The opposite direction leaves 12 px whatever the scale, and the other scales leave the photo 1 to 2% too large (15 px or more). With the scale outside the polynomial it leaves 0.93.
- **The crop** the JPEG shows (block 0x0B) is 0.3% smaller than the raw image. Its half-diagonal fits a little worse (0.893), so the raw image's is the one used.
- **Fringes** (`fringes.py`). The constants are offsets from 1, not ratios. Red and green matched over 131 patches give 1.03 times the red the block predicts. Blue had only 26 usable patches: near the edge it measures +2.95 px against +2.85 predicted, on two of them.
- **The optical centre** can't be told apart in these shots, where it moved 2 px. Its sign is Adobe's: the same record's DNG of another Z 8 raw has its warp's centre at 0.5 + x / width and 0.5 + y / height of that file's values.
- **Vignetting.** The polynomial rises to 1.35 at the corner, so it is a gain. That it undoes all of the falloff is ExifTool's description, not measured here: that needs a flat field.

Not covered yet: any other body or lens, a crop mode, a turned photo with a large stabiliser shift, and how the photo looks in the app.

## Canon

**The lens packet, maker note tag 0x4015.** Three of its four layouts hold:

- a run of ascending radius knots (12 to 22);
- a distortion curve: 16384, then one value per knot; a value over 16384 is the recorded radius over the corrected one, which is how Redlamp tabulates distortion;
- a vignetting curve: 8191, then one value per knot; a value over 8192 is the light left at that radius.

The layout can't be told from the version byte. It has to be recognised by its structure and by finding 16384 where the distortion curve should start. The fourth layout, seen on the original EOS R6 with adapted EF lenses, has two distortion curves, and how they combine isn't known: that case should get no correction.

**The timed record, CTMD type 14**, on the R5 Mark II, R6 Mark III and R8 Mark II: 328 bytes with fixed offsets, one vignetting curve and three curves around 16384 whose meanings aren't known. One is presumably distortion, and the others may be red and blue.

Open questions, each answerable from sample files:

1. **The knots' unit.** In the timed record they always end at 4543. That is 210 times full frame's half-diagonal of 21.63 mm, which may be chance. An APS-C body would settle it.
2. **Where the packet is.** On the EOS M50 ExifTool finds it only in the CR3's timed metadata, not in the static maker note. Redlamp reads the CMT2 box today (`CropFactor.swift`) but no timed metadata, so the reader may need a small track parser.
3. **Which DSLRs carry curves**, if any.
4. **Chromatic aberration.** Not decoded in the packet. Redlamp's own Remove Chromatic Aberration measures it from the photo meanwhile.

## Checking it

LNS-02's scripts (`research/lens-corrections/lns-02/`) already match points between a camera's JPEG and its uncorrected raw. The samples are on raw.pixls.us, which this cloud session can't reach, so this runs on the Mac:

1. Download one sample per body: about 12 Nikon Z bodies and 14 Canon R bodies are in `docs/cameras.md`.
2. Read each block with a short script, and list the values and the switches.
3. Keep samples whose camera corrected the JPEG. For each, compare the model's radii with the measured pairs, trying both directions and the likely units. LNS-02 accepted Panasonic's within 1% of the best free fit and OM System's within 0.2%.
4. Then the camera bench, before and after: framing scale and edge correlation.

## Building it

| Step | Size |
| --- | --- |
| Nikon on more bodies: raw.pixls.us's 12, through the camera bench | S |
| Confirm Canon's packet and the timed record | S to M |
| Canon's reader, including the timed track if it's needed | M |

S is up to a week and M one to three weeks, as in the tracker's own sizes.

For existing edits, a correction the file carries comes before a lens profile. A Nikon or Canon photo that uses an LCP file today keeps it under its own process version and moves to the camera's correction only when the edit is updated.

## Proposed tracker row

LNS-20: the corrections Nikon Z and Canon R raws carry: distortion, vignetting, Nikon's lateral chromatic aberration and optical centre, from a new process version; Canon after Nikon. Adopt, P2, M, depends on LNS-02. #558, #576.

## Left for the Mac

Nothing of this branch has been built with Xcode. The engine API, the lens reader and their tests were compiled and run on Linux.

1. Build, and run the test suite.
2. Record process 22's references and commit them (`tests/golden/process/README.md` has the command); `ProcessStabilityTests` fails until they are there.
3. The camera goldens of the Nikon Z samples change if their files carry a correction: look at each, then record them again.
4. The camera bench on the Nikon Z samples, before and after: framing and edge correlation.
5. Look at a Z raw with the correction on and off, a turned one among them, and at an older edit with a lens profile, which must not change.
