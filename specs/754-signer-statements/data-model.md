# Data (issue 754)

- **Payment placement.** For each step: the outputs the step places (address, value) and the payer's change address. "Nothing but payments" means every output is either placed by the step or goes to the payer's change address.
- **Deployment scripts.** The set of script hashes of one ckeri deployment, as read by `ckeri registry overlay`. "Only deployment scripts" means every minting policy, spent script credential and invoked script belongs to that set.
- **Declared transaction shape** (commitment, attestation). Fields only as the validator reads them, each cited by validator file and line.
