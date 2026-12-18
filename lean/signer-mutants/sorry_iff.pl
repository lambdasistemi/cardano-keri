#!/usr/bin/perl
# usage: sorry_iff.pl FILE PATTERN : replace the proof of every theorem whose name matches PATTERN by sorry.
undef $/;
my ($f, $pat) = @ARGV; open(F, "<", $f) or die; my $s = <F>; close F;
$s =~ s/(theorem (?:$pat)\b.*?:= by)\n(?:[ ]+[^\n]*\n)+/$1 sorry\n/sg;
open(F, ">", $f) or die; print F $s; close F;
