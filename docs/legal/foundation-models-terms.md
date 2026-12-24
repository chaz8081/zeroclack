# Foundation Models framework terms review

> **Review of 2026-12-01.** To be repeated before zclack is shared ([backlog](../backlog.md), item 12).

Date: 2026-12-01. Backlog item 13. Related: ADR-010 (AI cleanup), PRIVACY.md, THIRD_PARTY_LICENSES.md.

This is an engineering reading of public Apple pages, not legal advice.

## Sources

| Source | URL | Read |
|---|---|---|
| Acceptable use requirements for the Foundation Models framework | https://developer.apple.com/apple-intelligence/acceptable-use-requirements-for-the-foundation-models-framework/ (also https://developer.apple.com/support/terms/acceptable-use-requirements-for-the-foundation-models-framework) | Fully. Shows no effective date or version, only a 2026 copyright footer. Scope quote: "use, prompt, or expose the Foundation Models framework" (Apple). |
| Apple Developer Program License Agreement (PLA), definitions in 1.2 and 3.3.11(A) | https://developer.apple.com/support/terms/apple-developer-program-license-agreement/ | Partly (page is about 660,000 characters; read to about character 200,000). Definitions, 3.3.11(A) and the AI item in 3.2 were found. Agreement date and version were not visible. |
| Foundation Models documentation, and the `permissiveContentTransformations` page | https://developer.apple.com/documentation/foundationmodels | Not readable: the pages are script-rendered and returned only titles. Nothing is claimed from them here. |

A web search limited to apple.com also returned the PLA news post (https://developer.apple.com/news/?id=a233fmpw), which was not fetched. It describes the 3.2 AI item and the new 3.3.11(A).

## Summary of the requirements

1. **Acceptable use requirements (AUR).** The AUR apply to developers who use, prompt or expose the framework, and to any model it reaches. They also cover encouraging or enabling others to do so. The page has only prohibitions (20 items), grouped as:
   - Law and child safety.
   - Violence, weapons, self-harm.
   - Hateful, harassing, defamatory or adult content, and harmful dependency.
   - Fraud, deception, misrepresenting Apple.
   - Biometric classification, profiling people, predicting criminality.
   - Unsupervised or inaccurate high-risk decisions (employment, medical, legal, finance).
   - Infringing IP, publicity or privacy rights; attacking systems.
   - Circumventing the framework's safety policies, guardrails or restrictions.
   - Reproducing or identifying Apple's model training data.
   - Removing AI-content watermarks or content credentials.
2. **PLA 3.3.11(A).** Using the framework (or a model it accesses, including through an Adapter) means agreeing to follow the AUR and to maintain reasonable guardrails that support them.
3. **PLA 3.2 AI item** (paraphrased from the page): do not use or prompt Apple software or services to generate content you know or should know is unlawful, harmful or infringing; do not use Apple model output to train, fine-tune or improve another AI model; do not access Apple models programmatically except as permitted; you warrant you have rights to the information you input.
4. The AUR are "as may be updated from time-to-time" (PLA definition), so they can change without a code change.

## Personal use versus distribution

- The PLA binds enrolled Apple Developer Program members. The AUR page itself addresses any developer using the framework.
- Today zclack is built and run locally by its owner with a local self-signed identity (backlog item 12), not distributed. Whether the owner's free-tier Xcode and SDK license terms carry equivalent AI terms was not verified here (unclear). Treat the AUR as applying anyway.
- When zclack is distributed (Developer ID, item 12), the owner will be a Program member and 3.3.11(A) applies directly. Every user of the app then runs Apple's model through zclack, so the "enable others" reach of the AUR applies. No App Store review is involved for Developer ID, but the PLA still applies.
- Nothing found requires an in-app attribution, a notice to users, or a registration for using `SystemLanguageModel`.

## Checklist

| Requirement | zclack behavior | Status |
|---|---|---|
| On-device model through the documented API only (no programmatic access outside the permitted API) | `SystemLanguageModel` through `LanguageModelSession` only. No private API, no scraping of the model. | Compliant |
| AUR 1-16: no unlawful, harmful, hateful, adult, fraudulent or profiling use | The model rewrites the user's own dictated text (fillers, restarts). It does not generate new content, answer questions or follow instructions in the text (prompt v3, ADR-010). It classifies and profiles no one. | Compliant for zclack's design. The user's dictation is the user's own content, and the output replaces only that text. |
| AUR 14: high-risk domains (medical, legal, finance, employment) without supervision | Cleanup is not a decision. The user may dictate such text, but numbers, names and negations are guarded and the user reads the result before sending it. | Compliant. Risk is low; keep "never add information" and the guard as they are. |
| AUR 17 and 3.3.11(A): do not circumvent guardrails; maintain reasonable guardrails | zclack uses `.permissiveContentTransformations`, a guardrails mode Apple provides for transforming user text (ADR-010). That is a documented API choice, not a bypass of Apple's safety policies. zclack adds its own guardrails: fixed instructions, no free-form prompt from the user, `CleanupGuard` (rejects added words, changed numbers, names, negations, big edits), and fallback to rules output. | Compliant, but this is the one item to watch: Apple's docs for the mode could not be read. Re-check them before distribution. |
| AUR 15: IP, publicity, privacy of others | Text stays on the Mac (PRIVACY.md); the sandbox has no network entitlement; Private Cloud Compute never used. | Compliant |
| AUR 18-19: Apple training data | zclack never asks for or surfaces training data. Prompt is fixed. | Compliant |
| AUR 20: watermarks and content credentials | Plain text; none handled. | Compliant (not applicable) |
| PLA 3.2: do not train or improve another AI model with Apple model output | Output is inserted as text. Not used for training. The eval corpus in `docs/records/evaluations/` is used only to measure; no model is trained or tuned from model output. No Adapter is used. | Compliant. Keep it so: never feed cleanup output into a fine-tune. |
| PLA 3.2: rights to the input | Input is the user's own speech. Developer test inputs are the owner's phrases or public test data. | Compliant |
| Attribution or disclosure duty | None found in the AUR or PLA text read. | Compliant (none required) |
| Effective date or version of the AUR | Not shown on the page. | Unclear (cannot be pinned; recheck at release) |
| PLA full text beyond character 200,000, and Apple documentation pages | Not read or not renderable. | Unclear |
| Personal-use license status of the owner's account | Not verified. | Unclear |

Items marked "needs action": none are required before personal use. Two follow-ups before distribution (item 12):

1. Re-read the AUR page, PLA 3.3.11(A) and the Foundation Models documentation (including the guardrails page) in a browser, and update this file's date.
2. Decide whether to state the AUR obligation to users (see below).

## Changes made

- THIRD_PARTY_LICENSES.md: a verification note for the Apple FoundationModels row, stating the AUR and PLA 3.3.11(A) apply and that this review found no attribution duty.
- PRIVACY.md: unchanged. It already says AI cleanup is on-device and optional. Nothing in Apple's terms requires user-facing disclosure.
- No code changes.

## Recommended standing rules

- Keep the model limited to transforming the user's own dictation; do not add features that generate content, summarize, translate for others, profile or classify people, or make decisions (they would need a new AUR review and an ADR).
- Never use Foundation Models output as training or tuning data. Do not add Adapters without a review.
- Keep `CleanupGuard` and the fixed instructions as the "reasonable guardrails" for 3.3.11(A).
