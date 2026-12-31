# Exports of a rotation whose witnesses did not all answer

Made with `kli` of KERIpy 1.3.5 against local witnesses: one identifier with one signing key and three witnesses,
threshold two, rotated once, then `kli export`. Every key was made for the export and only public keys are in the
files.

| file | how it was made |
|---|---|
| `kli-export-rotation-no-receipts.cesr` | the three witnesses stopped before `kli rotate`, which was cut after a minute |
| `kli-export-rotation-witnesses-replaced.cesr` | the three witnesses stopped, cut and replaced by three running ones in the rotation |
| `kli-export-rotation-one-receipt.cesr` | two witnesses stopped before `kli rotate`, which was cut after a minute |
