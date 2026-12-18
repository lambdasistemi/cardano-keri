# Functions (issue 754)

Names are the Lean creator's to settle at the statements checkpoint. The required shape:

- `NothingButPayments (step) (tx) : Prop`, with a Bool mirror and a theorem stating the two agree;
- `OnlyDeploymentScripts (deployment) (tx) : Prop`, with a Bool mirror and a theorem stating the two agree;
- `signerAccepts (deployment) (step) (tx) : Prop`, the conjunction of the two statements and the step's own acceptance.
