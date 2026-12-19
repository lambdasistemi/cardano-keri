#!/usr/bin/perl
# usage: closure.pl DIR NAME... : the names, and every definition (def, abbrev, structure, inductive) of the
# Lean files of DIR whose text mentions one of them, repeatedly. Theorems are not definitions and are left out.
use strict; use warnings;
my ($dir, @seed) = @ARGV;
my %body;
for my $f (glob "$dir/*.lean") {
  open my $h, '<', $f or die; local $/; my $s = <$h>; close $h;
  while ($s =~ /^((?:private )?(?:def|abbrev|structure|inductive|class) (\S+)(?:(?!\n\n).)*)/msg) { $body{$2} = $1 }
}
my %in = map { $_ => 1 } grep { length } @seed;
my $grew = 1;
while ($grew) {
  $grew = 0;
  for my $n (keys %body) {
    next if $in{$n};
    for my $m (keys %in) {
      if ($body{$n} =~ /(?<![\w`.])\Q$m\E(?![\w`])/) { $in{$n} = 1; $grew = 1; last }
    }
  }
}
print join(' ', sort keys %in), "\n";
