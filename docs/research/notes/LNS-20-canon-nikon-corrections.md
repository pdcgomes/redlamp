# LNS-20: the lens corrections Canon and Nikon write into their raws

**Date:** 31 December 2026. **For:** #558 (Canon) and #576 (Nikon Z 8, NIKKOR Z 24-120mm f/4 S). **Status:** research; nothing is built, and nothing here has been checked on a raw file yet.

## Summary

- **Nikon Z: ready to build.** Every value a correction needs has a published description: distortion, vignetting, lateral chromatic aberration and the optical centre. What's left is confirming the signs and the radius's unit against the cameras' JPEGs.
- **Canon's R cameras: distortion and vignetting look feasible**, as sampled curves, but the packet comes in four layouts, the curves' radius unit isn't stated, and the chromatic aberration isn't decoded. More work and more risk than Nikon.
- **Canon's DSLRs and Nikon's F-mount DSLRs:** nothing found that could be relied on. They stay with lens profiles (LNS-04, LNS-14 to LNS-17).
- **It needs a new process version** (22), since photos already edited would render differently. That is the owner's call.
- **Recommendation:** Nikon Z first, Canon after it, both in one process version if Canon's checks pass in time.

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
- **Unit.** Blocks 0x05 and 0x07 carry a constant of 21.6 mm, which is full frame's half-diagonal, and the coefficients rescale with crop modes. So x is probably the radius over the half-diagonal of the frame in use. To confirm.
- **Centre.** 0.5 + x / width and 0.5 + y / height. Handheld shots reach about ±100 pixels, so leaving it out would show.
- **Vignetting.** The full polynomial corrects all the falloff; the camera's JPEG applies only the stated strength (about 0.16 to 0.40 at Normal). Redlamp has to choose which one its default matches.
- **Fit with Redlamp.** `LensCorrection` already holds a centre, a scale per colour and a gain, tabulated over the radius. Nothing in the kernel changes.

`DistortionInfo2` (maker note 0x0053) is a longer form of the distortion block with three sets of coefficients. What separates the sets isn't documented, so 0xC7D5 is the one to read.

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
| Confirm Nikon on the samples | S |
| Nikon's reader, with synthetic tests like Panasonic's, and process 22 | S |
| Confirm Canon's packet and the timed record | S to M |
| Canon's reader, including the timed track if it's needed | M |

S is up to a week and M one to three weeks, as in the tracker's own sizes.

For existing edits, a correction the file carries comes before a lens profile. A Nikon or Canon photo that uses an LCP file today keeps it under its own process version and moves to the camera's correction only when the edit is updated.

## Proposed tracker row

LNS-20: the corrections Nikon Z and Canon R raws carry: distortion, vignetting, Nikon's lateral chromatic aberration and optical centre, from a new process version; Canon after Nikon. Adopt, P2, M, depends on LNS-02. #558, #576.
