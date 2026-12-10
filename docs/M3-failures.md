# M3 Failing Cases by Cause

Made on 2026-12-08 from `3359f67` with `swift run -c release XMLConformance --failures`, which prints each failing case with its type, its path, and the reason. All 272 failures are listed under one cause each. Several share a root: the internal and external subsets have separate declaration parsers (`DTDParser.swift` and `ExternalSubset.swift`), each with its own gaps, and entity references in content become text instead of being parsed.

| Cause | Cases | Fixed by |
| --- | ---: | --- |
| D1: Comments and processing instructions between declarations | 75 | Step 2 |
| D2: ATTLIST enumerations and NOTATION types | 40 | Step 2 |
| D3: Content models, including PE references inside them | 33 | Step 2 |
| D4: ENTITY declarations with NDATA or PE references | 21 | Step 2 |
| D5: NOTATION with a public ID only | 9 | Step 2 |
| D6: External general entities in content | 21 | Step 3 |
| D7: External parameter entities referenced from the internal subset | 7 | Step 2 |
| D8: PE references inside external-subset declarations | 13 | Step 2 |
| E: Cases of type `error` | 6 | Step 7 |
| W1: Entity replacement text not parsed as content | 11 | Step 3 |
| W2: DTD grammar too lax | 26 | Step 2 |
| W3: Namespace rules on DTD-declared names and defaults | 4 | Step 5 |
| W4: External entities in standalone documents and attribute values | 3 | Step 4 |
| X: Harness and one-off bugs | 3 | Step 7 |
| **Total** | **272** | |

## D1: Comments and processing instructions between declarations (75)

The external-subset parser accepts only declarations, conditional sections, and PE references; `<!--` and `<?` stop it ("unknown markup declaration in external subset"). Production [29] `markupdecl` includes `PI` and `Comment`, and [31] `extSubsetDecl` allows them anywhere a declaration can go.

`pr-xml-little`, `pr-xml-utf-16`, `pr-xml-utf-8`, `weekly-little`, `weekly-utf-16`, `weekly-utf-8`, `not-sa01`, `not-sa02`, `not-sa03`, `optional`, `sa03`, `sa05`, `v-pe00`, `id01`, `id02`, `id03`, `inv-not-sa01`, `inv-not-sa02`, `inv-not-sa04`, `inv-not-sa05`, `inv-not-sa06`, `inv-not-sa07`, `inv-not-sa08`, `inv-not-sa09`, `inv-not-sa10`, `inv-not-sa11`, `inv-not-sa12`, `inv-not-sa13`, `inv-not-sa14`, `optional01`, `optional02`, `optional03`, `optional04`, `optional05`, `optional06`, `optional07`, `optional08`, `optional09`, `optional10`, `optional11`, `optional12`, `optional13`, `optional14`, `optional20`, `optional21`, `optional22`, `optional23`, `optional24`, `optional25`, `root`, `o-p69pass1`, `ibm-valid-P09-ibm09v03.xml`, `ibm-valid-P09-ibm09v05.xml`, `ibm-valid-P11-ibm11v03.xml`, `ibm-valid-P11-ibm11v04.xml`, `ibm-valid-P12-ibm12v01.xml`, `ibm-valid-P12-ibm12v02.xml`, `ibm-valid-P12-ibm12v03.xml`, `ibm-valid-P12-ibm12v04.xml`, `ibm-valid-P13-ibm13v01.xml`, `ibm-valid-P31-ibm31v01.xml`, `ibm-valid-P51-ibm51v02.xml`, `ibm-valid-P61-ibm61v01.xml`, `ibm-valid-P61-ibm61v02.xml`, `ibm-valid-P62-ibm62v01.xml`, `ibm-valid-P62-ibm62v02.xml`, `ibm-valid-P62-ibm62v03.xml`, `ibm-valid-P62-ibm62v04.xml`, `ibm-valid-P62-ibm62v05.xml`, `ibm-valid-P64-ibm64v01.xml`, `ibm-valid-P64-ibm64v02.xml`, `ibm-valid-P64-ibm64v03.xml`, `ibm-valid-P65-ibm65v01.xml`, `ibm-valid-P65-ibm65v02.xml`, `rmt-e2e-19`

## D2: ATTLIST enumerations and NOTATION types (40)

`(1|2)` and `NOTATION (n1|n2)` are rejected ("invalid name in DTD", "attribute default value must be quoted"). Productions [57]–[59]: an enumeration holds `Nmtoken`s, not `Name`s, and `NOTATION` takes `S` then a group.

`valid-sa-076`, `valid-sa-077`, `valid-sa-090`, `not-sa04`, `sa02`, `sa04`, `v-sgml01`, `attr03`, `attr04`, `attr07`, `attr15`, `attr16`, `o-p07pass1`, `o-p54pass1`, `o-p57pass1`, `o-p58pass1`, `o-p59pass1`, `o-e2`, `ibm-invalid-P32-ibm32i04.xml`, `ibm-invalid-P58-ibm58i01.xml`, `ibm-invalid-P58-ibm58i02.xml`, `ibm-invalid-P59-ibm59i01.xml`, `ibm-invalid-P60-ibm60i03.xml`, `ibm-valid-P54-ibm54v02.xml`, `ibm-valid-P57-ibm57v01.xml`, `ibm-valid-P58-ibm58v01.xml`, `ibm-valid-P58-ibm58v02.xml`, `ibm-valid-P59-ibm59v01.xml`, `ibm-valid-P59-ibm59v02.xml`, `ibm-valid-P60-ibm60v04.xml`, `ibm-valid-P63-ibm63v01.xml`, `ibm-valid-P63-ibm63v02.xml`, `ibm-valid-P63-ibm63v03.xml`, `ibm-valid-P63-ibm63v04.xml`, `ibm-valid-P63-ibm63v05.xml`, `ibm-valid-P82-ibm82v01.xml`, `rmt-e2e-2a`, `rmt-e2e-2b`, `rmt-e3e-06g`, `rmt-e3e-06h`

## D3: Content models, including PE references inside them (33)

"expected > in ELEMENT": whitespace before `>`, an occurrence operator after a group such as `(a,b)?`, and PE references inside the declaration in the external subset. Productions [45]–[51] and §4.4.8.

`invalid--005`, `invalid--006`, `v-pe02`, `o-p47pass1`, `ibm-invalid-P39-ibm39i01.xml`, `ibm-invalid-P39-ibm39i02.xml`, `ibm-invalid-P39-ibm39i03.xml`, `ibm-invalid-P39-ibm39i04.xml`, `ibm-invalid-P41-ibm41i01.xml`, `ibm-invalid-P41-ibm41i02.xml`, `ibm-invalid-P45-ibm45i01.xml`, `ibm-invalid-P49-ibm49i01.xml`, `ibm-invalid-P50-ibm50i01.xml`, `ibm-invalid-P51-ibm51i01.xml`, `ibm-invalid-P51-ibm51i03.xml`, `ibm-valid-P32-ibm32v04.xml`, `ibm-valid-P39-ibm39v01.xml`, `ibm-valid-P40-ibm40v01.xml`, `ibm-valid-P41-ibm41v01.xml`, `ibm-valid-P42-ibm42v01.xml`, `ibm-valid-P43-ibm43v01.xml`, `ibm-valid-P44-ibm44v01.xml`, `ibm-valid-P45-ibm45v01.xml`, `ibm-valid-P47-ibm47v01.xml`, `ibm-valid-P49-ibm49v01.xml`, `ibm-valid-P50-ibm50v01.xml`, `ibm-valid-P51-ibm51v01.xml`, `ibm-valid-P52-ibm52v01.xml`, `ibm-valid-P54-ibm54v01.xml`, `ibm-valid-P68-ibm68v01.xml`, `ibm-valid-P68-ibm68v02.xml`, `ibm-valid-P69-ibm69v01.xml`, `ibm-valid-P69-ibm69v02.xml`

## D4: ENTITY declarations with NDATA or PE references (21)

"expected > in ENTITY": `NDATA n` after an external ID ([73], [76]), and PE references inside the declaration in the external subset.

`valid-sa-091`, `notation01`, `v-pe03`, `inv-dtd02`, `o-p71pass1`, `o-p72pass1`, `o-p75pass1`, `ibm-invalid-P56-ibm56i11.xml`, `ibm-invalid-P56-ibm56i12.xml`, `ibm-invalid-P56-ibm56i13.xml`, `ibm-invalid-P56-ibm56i14.xml`, `ibm-invalid-P56-ibm56i15.xml`, `ibm-invalid-P76-ibm76i01.xml`, `ibm-valid-P70-ibm70v01.xml`, `ibm-valid-P78-ibm78v01.xml`, `ibm-valid-P79-ibm79v01.xml`, `rmt-e2e-9a`, `rmt-e2e-9b`, `rmt-e3e-06b`, `rmt-e3e-06d`, `rmt-e3e-06i`

## D5: NOTATION with a public ID only (9)

`<!NOTATION n PUBLIC "x">` is legal: [82]–[83] allow `PublicID` alone in a notation declaration, unlike an entity declaration.

`valid-sa-069`, `attr02`, `attr11`, `attr12`, `o-p12pass1`, `o-p29pass1`, `o-p73pass1`, `o-p76pass1`, `ibm-valid-P56-ibm56v08.xml`

## D6: External general entities in content (21)

`&e;` for `<!ENTITY e SYSTEM "x.ent">` fails with "undefined entity". The entity must be fetched through the resolver, its text declaration read, and its text parsed as `content` (§4.2.2, §4.3.2).

`valid-ext-sa-001`, `valid-ext-sa-002`, `valid-ext-sa-003`, `valid-ext-sa-004`, `valid-ext-sa-005`, `valid-ext-sa-006`, `valid-ext-sa-007`, `valid-ext-sa-008`, `valid-ext-sa-009`, `valid-ext-sa-011`, `valid-ext-sa-013`, `valid-ext-sa-014`, `ext01`, `ext02`, `rmt-e3e-13`, `invalid-bo-1`, `invalid-bo-2`, `invalid-bo-3`, `invalid-bo-4`, `invalid-bo-5`, `invalid-bo-6`

## D7: External parameter entities referenced from the internal subset (7)

`%e;` for `<!ENTITY % e SYSTEM "x.ent">` between declarations fails with "undefined parameter entity". Its text is read like the external subset (§2.8, WFC: PE Between Declarations).

`valid-sa-097`, `valid-not-sa-005`, `valid-not-sa-011`, `valid-not-sa-012`, `valid-not-sa-026`, `rmt-e2e-18`, `rmt-e2e-60`

## D8: PE references inside external-subset declarations (13)

In the external subset a PE reference may appear inside a declaration and inside an entity value (§2.8, §4.4.5, §4.4.8). The parser treats `%` and `&` there as errors.

`valid-not-sa-003`, `valid-not-sa-004`, `valid-not-sa-018`, `valid-not-sa-019`, `valid-not-sa-020`, `valid-not-sa-021`, `valid-not-sa-023`, `valid-not-sa-024`, `valid-not-sa-025`, `valid-not-sa-031`, `pe01`, `o-p09pass1`, `rmt-e2e-14`

## E: Cases of type `error` (6)

The harness requires `error` cases to be rejected, but XML 1.0 §1.2 says a processor "may" detect an error. Two need validation (E34, E57). Decide this in a decision record before coding (step 7).

`uri01`, `o-p11pass1`, `rmt-e2e-34`, `rmt-e2e-57`, `rmt-ns10-005`, `rmt-ns10-006`

## W1: Entity replacement text not parsed as content (11)

`&e;` in content is returned as text. Its replacement text must be parsed as content, and the element and markup boundaries must nest inside the entity (§4.3.2, §4.4.2). That is why `"</foo><foo>"`, `"&#60;foo>"`, `"&#38;#9"`, and an XML declaration in an entity are not well-formed.

`not-wf-sa-074`, `not-wf-sa-090`, `not-wf-sa-092`, `not-wf-sa-103`, `not-wf-sa-115`, `not-wf-sa-116`, `not-wf-sa-117`, `not-wf-sa-119`, `not-wf-sa-120`, `not-wf-sa-153`, `not-wf-sa-182`

## W2: DTD grammar too lax (26)

Junk the productions forbid is accepted: `#CURRENT` and `#implied` defaults ([60]), bad `PubidChar`s ([13]), `#PCDATA` not first in a mixed model ([51]), no space after `PUBLIC` ([75]), and `&#002f;` in an entity value ([66]).

`attlist08`, `attlist09`, `pubid01`, `pubid02`, `pubid04`, `o-p51fail6`, `o-p51fail7`, `o-p53fail4`, `o-p60fail1`, `o-p60fail2`, `o-p71fail4`, `o-p72fail2`, `o-p75fail1`, `o-p75fail2`, `ibm-not-wf-P41-ibm41n13.xml`, `ibm-not-wf-P41-ibm41n14.xml`, `ibm-not-wf-P52-ibm52n02.xml`, `ibm-not-wf-P53-ibm53n01.xml`, `ibm-not-wf-P53-ibm53n06.xml`, `ibm-not-wf-P60-ibm60n01.xml`, `ibm-not-wf-P60-ibm60n02.xml`, `ibm-not-wf-P60-ibm60n05.xml`, `ibm-not-wf-P60-ibm60n07.xml`, `ibm-not-wf-P66-ibm66n01.xml`, `ibm-not-wf-P71-ibm71n01.xml`, `ibm-not-wf-P75-ibm75n05.xml`

## W3: Namespace rules on DTD-declared names and defaults (4)

Defaulted attributes from `ATTLIST` (such as `xmlns:a`) must go through namespace processing, and entity, notation, and PI names must not contain a colon in a namespace-aware parse.

`rmt-ns10-012`, `rmt-ns10-043`, `rmt-ns10-044`, `rmt-ns-e1.0-13c`

## W4: External entities in standalone documents and attribute values (3)

WFC: Entity Declared (§4.1) when `standalone="yes"`, and WFC: No External Entity References (§3.1) in attribute values, including through an internal entity.

`ibm-not-wf-P32-ibm32n09.xml`, `ibm-not-wf-P41-ibm41n11.xml`, `ibm-not-wf-P68-ibm68n06.xml`

## X: Harness and one-off bugs (3)

`rmt-e2e-50` is `VERSION="1.1"` and is out of scope; `ibm05v02` has `NAMESPACE="no"`, so a colon in a PI target is legal, but the scanner rejects that colon whatever `namespaceAware` says (`Scanner.swift`). `invalid-not-sa-022` writes `<![ %e; <!ATTLIST …> ]]>` with `%e;` = `INCLUDE[`: the keyword and the `[` both come from the PE, padded with spaces (§4.4.8), and that is how step 2's reader handles it.

`x-ibm-1-0.5-valid-P05-ibm05v02.xml`, `invalid-not-sa-022`, `rmt-e2e-50`
