# How hot do torn metal fragments get? A reality check

Research notes only. Nothing here changes the app. All sources were read on 2026-12-06.

**The question.** Impact Lab now shows copper pieces torn from a plate by a steel sphere at 500 m/s reaching about +950 °C above room temperature. Is that plausible?

**Short answer: too hot, probably by a factor of two to five for a whole fragment.** +950 °C would put copper within about 100 °C of the point where it starts to melt (1065 °C). No measurement found in this pass shows copper getting that hot when it is torn or sheared at these speeds, and the strain needed to get there (about 12, see below) is two to five times the strain at which the app's own copper tearing law says the piece should already have broken off. Only very thin shear bands in hard, strong metals have been measured that hot.

Labels used in this file:

- **measured**: the number is a reading from an experiment, read in the source.
- **estimate**: a model or simulation result, or my own hand calculation (marked "my calculation").
- **secondary**: the source was not read directly; the number was read as quoted by another paper or report, which is named.

## Part A1. Measured or estimated peak temperatures in sheared or torn metal

| Metal | Condition | Speed or strain rate | Peak temperature (rise or absolute, as printed) | Method | Type | Source |
|---|---|---|---|---|---|---|
| Low carbon steel (AISI 1018, cold rolled) | Thin-walled tube, dynamic torsion | 1000–5000 /s | About 450 °C at the centre of the shear band (20 µm spot); band average about 240 °C (250 µm spot); outside the band below about 80 °C | 10-element InSb infrared detector array | measured | K. A. Hartley, J. Duffy and R. H. Hawley, "Measurement of the temperature profile during shear band formation in steels deforming at high strain rates", Brown University report to the Army Research Office, DAAG 29-85-K-0003/2 (1986), https://apps.dtic.mil/sti/pdfs/ADA169167.pdf (published later in J. Mech. Phys. Solids 35 (1987), not read) |
| Low carbon steel (AISI 1020, hot rolled) | Same | Same | About 455 °C at the band centre | Same | measured | Same |
| Steels and Ti-6Al-4V, general | Dynamic torsion | About 10³ /s | About 400–500 °C in the band, which the review calls a lower bound because of spot size | Infrared, 17–35 µm spots | secondary | Duffy group work as summarised by K. Viswanathan, S. Yadav and D. Sagapuram, "Shear bands in materials processing" (2020), https://arxiv.org/pdf/2007.01798 |
| Maraging steel (C-300, about 1.9 GPa strength) | Pre-notched plate, edge impact, propagating shear band | Impact at 42.8 m/s | About 1427 °C (1700 K), about 90% of its melting point, at the moving band | 16-element InSb infrared array | measured | M. Zhou, A. J. Rosakis and G. Ravichandran, "Dynamically propagating shear bands in impact-loaded prenotched plates I", J. Mech. Phys. Solids 44(6) (1996) 981–1006, https://authors.library.caltech.edu/55252/ |
| Titanium alloy Ti-6Al-4V | Thin-walled tube, dynamic torsion (torsional Kolsky bar) | Not recorded in this check | Peak 440 °C in one test (TA76) and 550 °C in another (TA83), inside the shear band. Peaks were reached about 10–20 µs after strong localisation began; most tests first showed a lower plateau of about 175–300 °C | Infrared detectors | measured; checked by Joseph on 2026-12-06 in the paper on the publisher's site (found with the site's AI assistant, then each number confirmed against the paper's table or text) | S.-C. Liao and J. Duffy, "Adiabatic shear bands in a Ti-6Al-4V titanium alloy", J. Mech. Phys. Solids 46(11) (1998) 2201–2231, doi:10.1016/s0022-5096(98)00044-1 |
| Titanium alloy Ti-6Al-4V | Pre-notched plate, edge impact, propagating shear band | Not given in the abstract read | Up to about 600 °C | High-speed infrared detectors | measured (abstract only) | Caltech conference paper, CONF-950686 (1995), https://www.osti.gov/biblio/175395 |
| Titanium alloy Ti-6Al-4V | Tension, failure point | 6000 /s, nominal strain 0.3 | About +155 °C at the failure point (the camera could not resolve the very highest local strains) | Infrared camera plus image correlation | measured | J. L. Smith, "Full-field measurement of the Taylor-Quinney coefficient in tension tests of Ti-6Al-4V, aluminum 2024-T351, and Inconel 718 at various strain rates", FAA report DOT/FAA/TC-TT-20/40 (2020, Ohio State dissertation 2019), https://rosap.ntl.bts.gov/view/dot/89370/dot_89370_DS1.pdf |
| Commercially pure titanium | Slow orthogonal cutting, 10 mm/s | About 40 /s in the shear zone | About 140 °C in the shear zone, 160 °C peak | Infrared camera | measured (lower-rate analogue) | A. Udupa et al., "What can plastic flow fields tell us about heat sources in deformation processing?", JOM (2021), doi:10.1007/s11837-021-05071-5 |
| Brass (alloy 332) | Cutting at 75–220 m/min | Not printed | About 187 °C in the tool–chip contact, up to about 352 °C in the transition zone | Two-colour infrared through a sapphire tool | secondary (lower-rate analogue, a copper alloy) | Quoted in Udupa et al. (2021), same DOI |
| Copper (OFHC) | Simulated shear band, with strain hardening | 2×10⁴ to 10⁵ /s | About +100 °C in the band; bands form only at a nominal strain of about 4.2 | Numerical model | estimate | N. A. Kudryashov, P. N. Ryabov and A. S. Zakharchenko, "Self-organization of adiabatic shear bands in OFHC copper and HY-100 steel", https://arxiv.org/pdf/1409.7173 |
| Steel (HY-100) | Same model | Same | About +250 °C in the band, localisation at nominal strain about 1.4 | Numerical model | estimate | Same |
| Copper (OFHC) | Uniform adiabatic straining, Johnson–Cook strength with its own heat softening, no heat loss | 10⁴ to 10⁵ /s | +200 °C needs plastic strain about 1.9; +500 °C about 4.5; +950 °C about 12 (heat share 0.9). With heat share 0.6: 2.6, 6.3, 17. With heat share 0.4, +950 °C is never reached (heating stalls near +900 °C because the metal goes soft) | Hand calculation, copper constants from `research/jc-constants/JC_CONSTANTS.csv` (A 90, B 292, n 0.31, C 0.025, m 1.09, melt 1356 K), density 8960 kg/m³, specific heat 385 J/kg·K | estimate (my calculation) | This file |

**Copper itself.** No published temperature measurement of torn or sheared copper at 100–1000 m/s was found in this pass. Copper resists shear banding: it hardens strongly and conducts heat more than twenty times better than titanium alloys, so heat leaks out of a band quickly. Two copper infrared studies were found but give their results in figures only (Nieto-Fuentes, Osovski and Rittel, MethodsX 7 (2020) 100914, doi:10.1016/j.mex.2020.100914; Salehi and Kingstedt, Int. J. Impact Eng. 178 (2023) 104593, doi:10.1016/j.ijimpeng.2023.104593).

**Aluminium.** No measured shear-band or fragment temperature for aluminium at these speeds was found in this pass. Its melting range (about 580–650 °C for common alloys) caps any reading.

## Part A2. Taylor–Quinney fraction (share of plastic work turned into heat)

The app uses 0.9 for every metal, the classic value from slow, large-strain torsion tests. Newer high-rate measurements spread far wider and, for copper, mostly come out lower.

| Metal | Condition and loading | Strain rate | Heat share β | Strain dependence | Type | Source |
|---|---|---|---|---|---|---|
| Copper | Torsion, large strain | Slow | 0.89–0.96 (Taylor and Quinney); 0.905–0.92 (Farren and Taylor) | Close to constant | secondary | Farren and Taylor 1925 and Taylor and Quinney 1934, as quoted by Salehi and Kingstedt (2023), doi:10.1016/j.ijimpeng.2023.104593, and by Smith (2020) |
| Copper (high purity, single crystal and polycrystal) | Compression | High rate (Kolsky bar) | Polycrystal: 0.5 ≤ β ≤ 0.7 in the dynamic regime. β rises almost linearly with strain rate. The polycrystal has a smaller β than the single crystal (it stores more cold-work energy) | Not given in the parts read | measured; checked by Joseph on 2026-12-06 in the paper on the publisher's site (found with the site's AI assistant, then each number confirmed against the paper's table or text) | D. Rittel et al., "On the dynamically stored energy of cold work in pure single crystal and polycrystalline copper", Acta Mater. 60 (2012) 3719–3728, doi:10.1016/j.actamat.2012.03.029 |
| Copper (OFHC) | Compression | 3500–5400 /s | About 0.3–0.4 (60–70% of the work stored); no rate dependence found | Not given | measured (preprint) | J. C. Nieto-Fuentes, D. Rittel and S. Osovski, "On a dislocation-based constitutive model and dynamic thermomechanical considerations", preprint, https://engrxiv.org/preprint/download/3510/6280/5036 |
| Copper (polycrystal) | Compression | 1300–3100 /s | No rate dependence (values not printed in the text read) | — | secondary | Soares and Hokka, as quoted by Salehi and Kingstedt (2023) |
| Copper (OFHC), 1018 steel, 6061 aluminium, titanium, Ta-2.5W | Compression | About 3000 /s | 0.6–0.85 (integral) across these metals | — | secondary | Kapoor and Nemat-Nasser, Mech. Mater. 27 (1998) 1–12, as quoted by Smith (2020) |
| Steel (AISI 4340) | Compression, Kolsky bar | 1000–3000 /s | About 0.85 | — | secondary | Mason, Rosakis and Ravichandran, Mech. Mater. 17 (1994) 135–145, as quoted by Smith (2020) |
| Aluminium 2024 | Same | 1000–3000 /s | About 0.85 | — | secondary | Same |
| Aluminium 2024 (T351, T4, T6) | Compression and torsion | High rate | Below 0.5 at small strain, rising to nearly 1.0 once the metal stops storing energy; about 0.85–0.95 averaged over strain; not rate sensitive | Rises strongly with strain | measured (thesis abstract) | J. Hodowany, "On the conversion of plastic work into heat", Caltech PhD thesis (1997), https://thesis.caltech.edu/106/ |
| Aluminium 2024-T351 | Tension | 0.1 / 1 / 500 / 2000 / 6000 /s | 0.11 / 0.33 / 0.53 / 0.53 / 0.49 | Roughly constant after strain 0.05 at 1 /s | measured | Smith (2020), Table 3.2, same URL as above |
| Aluminium 2024 | Compression, tension, shear | 1200–7000 /s | 0.4 at strain 0.05, 0.25 at 0.10, then constant 0.25 to strain 0.30 | Falls with strain | secondary | Rittel, Zhang and Osovski, J. Mech. Phys. Solids 107 (2017) 96–114, doi:10.1016/j.jmps.2017.06.016, as quoted by Smith (2020) |
| Titanium alloy Ti-6Al-4V | Tension | 0.1 / 1 / 500 / 2000 / 6000 /s | 0.40 / 0.62 / 0.68 / 0.66 / 0.78 | Roughly constant to strain 0.25–0.35; rises to 0.7–0.8 at 6000 /s | measured | Smith (2020), Table 3.1 |
| Titanium alloy Ti-6Al-4V | Compression, Kolsky bar | 1000–3000 /s | 0.65 at strain 0.03, 0.95 at 0.05, 0.5 at 0.18 | Rises then falls | secondary | Mason et al. (1994), as quoted by Smith (2020) |
| Titanium alloy Ti-6Al-4V | Torsion | Not given | 0.6 at strain 0.02, 0.9 at 0.05, about 0.9 to 0.30 | Rises then flat | secondary | Macdougall, as quoted by Smith (2020) |
| Titanium alloy Ti-6Al-4V | Compression, tension, shear | 1200–7000 /s | 0.5 falling to 0.38 over strain 0.02–0.35 | Falls with strain | secondary | Rittel et al. (2017), as quoted by Smith (2020) |
| Commercially pure titanium | Compression and torsion | High rate | Above 0.3 strain nearly all work becomes heat; higher at higher rate | Rises with strain and rate | measured (thesis abstract) | Hodowany (1997) |
| Commercially pure titanium | Dynamic tension, compression, shear | High rate | 0.75–1.0, and depends on the loading mode (twinning in compression and shear) | — | secondary | Rittel et al. (2017), as quoted by C. K. C. Lieou and C. A. Bronkhorst, https://arxiv.org/pdf/2007.04270 |
| Stainless steels 303 and 316, CP titanium, Ti-6Al-4V | Tension, vacuum | 0.001–0.01 /s | Mostly 0.55–0.8 | — | secondary | Knysh, as quoted by Smith (2020) |

**Range found:** about 0.25 to 1.0 across these metals. For copper at high rate, the newer measurements sit at about 0.3–0.7 (0.5–0.7 in Rittel et al. 2012, checked in the paper), against 0.9 for slow large-strain twisting. For steels about 0.85. For aluminium 2024, 0.25–1.0 depending strongly on strain. For Ti-6Al-4V about 0.4–0.95. Several of these studies disagree for the same alloy because of strain measure (whole-test "integral" value or step "differential" value), loading mode and surface emissivity. They were not averaged.

## Part A3. Verdict on +950 °C copper fragments at 500 m/s

**Verdict: too hot as a whole-fragment temperature.** A thin strip along a torn edge might reach a few hundred °C, but not +950 °C averaged over a fragment.

Reasons, strongest first:

1. **Strain.** With the app's copper strength law and heat share 0.9, +950 °C needs a plastic strain of about 12 (my calculation above). The app's copper tearing law (Johnson and Cook 1985, D1 0.54, D2 4.89, D3 −3.03) breaks copper at about 2.3 in plain pulling and about 5.4 in pure shear at room temperature (about 15% more at 10⁵ /s). A piece that tears off at strain 2–5 should be about +200 to +500 °C at heat share 0.9 (my calculation), and less at the lower heat shares measured for copper.
2. **Measurements.** Measured shear-band peaks in steels and Ti-6Al-4V are 400–600 °C (Ti-6Al-4V 440 and 550 °C in Liao and Duffy 1998). Only a very strong maraging steel reached about 90% of its melting point, and only inside a moving band a few tens of micrometres wide. Copper, which resists banding, has no such measurement, and a copper band model gives about +100 °C.
3. **Heat share.** The app uses 0.9. High-rate copper measurements give 0.3–0.7, so the app's copper heating is likely 1.3 to 3 times too high on that count alone.
4. **No heat loss.** The app keeps all heat where it is made. Copper's heat spreads about 50 µm in 20 µs (my calculation from a diffusivity of about 1.1×10⁻⁴ m²/s), so in a real torn edge the hottest layer evens out with the cooler metal behind it within tens of microseconds. This only matters for zones narrower than a fraction of a millimetre, but that is exactly where such heat would be.
5. **A feedback worth checking.** The copper D5 = 1.12 term makes hot copper able to stretch further before it tears (failure strain about 2× higher near +950 °C). Together with heat softening, that lets a hot element keep straining and keep heating instead of breaking off. This may be how a piece reaches strain 12. Not tested here.

What this says the app number is: a numerically possible result of the model as set up (heat share 0.9, no heat loss, temperature-boosted failure strain), not a realistic fragment temperature. This file is a literature check only; no app run was made for it.

## Gaps

- No direct copper torn-fragment or shear-band temperature measurement at 100–1000 m/s was found.
- No aluminium shear-band temperature measurement was found.
- Some high-rate copper heat-share numbers are only in figures (Salehi and Kingstedt 2023; Soares and Hokka).
- Mason et al. (1994), Kapoor and Nemat-Nasser (1998), Macdougall, Knysh and the Duffy steel temperatures were read only as quoted by others.

## Part B

See `research/jc-damage/JC_DAMAGE.csv` and its README. This pass filled 304 stainless steel and 6061-T6, and added a commercially pure titanium row (still blank). A36 and brass are still blank.
