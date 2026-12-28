#!/usr/bin/perl
# usage: sorry_iff.pl FILE PATTERN : replace the proof of every theorem whose name matches PATTERN by sorry.
# With TERM=1 a proof written as a term (`:=` ending a line, the term indented below) is replaced too.
# A replacement stays within its declaration: no match crosses a line that begins at the margin, so a
# proof already replaced on its own line never reaches the next declaration.
undef $/;
my ($f, $pat) = @ARGV; open(F, "<", $f) or die; my $s = <F>; close F;
$s =~ s/(theorem (?:$pat)\b(?:(?!\n(?=\S)).)*?:= by)\n(?:[ ]+[^\n]*\n)+/$1 sorry\n/sg;
$s =~ s/(theorem (?:$pat)\b(?:(?!\n\n|\n(?=\S)).)*?:=)\n(?:[ ]+[^\n]*\n)+/$1 by sorry\n/sg if $ENV{TERM};
open(F, ">", $f) or die; print F $s or die; close F or die;
