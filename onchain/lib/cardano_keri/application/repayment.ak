//// The datum an output carries to name the input it repays (#757).
////
//// ## Responsibility
//// The Lean model's `Interpretation.decodeRepayment` and `repays`: a payment a
//// check owes for a spent input (a checkpoint's refund, hunter and convictor
//// payments, a request return's refund) counts only when made by an output
//// whose inline datum is the repayment datum naming that input. The check of
//// one input therefore never counts an output made for another, and one
//// output cannot satisfy two checks.
////
//// ## Dependencies
//// `application/held` for the datum type.
////
//// ## Invariants
//// The datum is `Constr 3 [Constr 0 [transaction id, output index]]`: the
//// fourth constructor of the application's datum sum (`HeldDatum.Repayment`),
//// holding the standard `OutputReference`. A datum hash, a bare reference,
//// another constructor, a datum with another number of fields or a reference of
//// another shape names nothing: an output names `ref` only when its inline
//// datum equals the datum written for `ref`.

use cardano/transaction.{InlineDatum, Output, OutputReference}
use cardano_keri/application/held.{Repayment}

/// The datum that names `ref`.
pub fn repayment_datum(ref: OutputReference) -> Data {
  let datum: Data = Repayment { repays: ref }
  datum
}

/// Whether `output` repays `ref`: its datum is the inline repayment datum
/// naming `ref`.
pub fn repays(output: Output, ref: OutputReference) -> Bool {
  when output.datum is {
    InlineDatum(datum) -> datum == repayment_datum(ref)
    _ -> False
  }
}
