# Data

- **composed transaction**: one `Custody.Transaction` together with the
  checkpoint spends it carries. Each carried spend is a checkpoint step the
  custody history records with that same transaction (its old output, action,
  flow and successor). Validation: every carried spend is a
  `CarrierHistory.spend` edge whose transaction is this one, and the
  application accepts the transaction's observation.
- **owed to an address**: the sum, over the application's return actions, of
  the refunds `requiredRefunds` lists for the address, plus, over the carried
  checkpoint spends, every flow payment (refund, hunter, convictor) whose
  address the interpretation maps the credential to. Addresses are compared
  in one form; the interpretation's `refundTo` is the bridge between an
  output credential and a checkpoint address.
- **paid to an address**: `paidTo` over the transaction's outputs.
- **composed-refunds-paid** (state invariant): for every address, paid is at
  least owed.
