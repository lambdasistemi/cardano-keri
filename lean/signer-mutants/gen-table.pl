#!/usr/bin/perl
# usage: gen-table.pl mutants2.sh results... ; prints the markdown table, the last result per id winning
use strict; use warnings; use utf8;
binmode(STDOUT, ':utf8');
my $script = shift; my %res;
for my $f (@ARGV) { open my $h, '<:utf8', $f or die; while (<$h>) { chomp; my ($id) = split ' '; $res{$id} = $_ if $id } close $h }
open my $s, '<:utf8', $script or die;
print "| id | the edit | result | killed by |\n|---|---|---|---|\n";
while (my $line = <$s>) {
  next unless $line =~ /^m[ui] (\S+) (\S+) (['"])(.*?)\3 (['"])(.*?)\5\s*$/s;
  my ($id, $file, $q, $old, $q2, $new) = ($1, $2, $3, $4, $5, $6);
  my $p = 0;
  $p++ while $p < length($old) && $p < length($new) && substr($old, $p, 1) eq substr($new, $p, 1);
  my $x = 0;
  $x++ while $x < length($old) - $p && $x < length($new) - $p && substr($old, -1 - $x, 1) eq substr($new, -1 - $x, 1);
  my $o = substr($old, $p, length($old) - $p - $x);
  my $n = substr($new, $p, length($new) - $p - $x);
  for ($o, $n) { s/¶/ /g; s/\s+/ /g; s/^\s+|\s+$//g; s/\|/\\|/g }
  $o = substr($o, 0, 70) . '…' if length($o) > 70;
  $n = substr($n, 0, 40) . '…' if length($n) > 40;
  my $edit = "`$o` → " . ($n eq '' ? '(nothing)' : "`$n`");
  my $r = $res{$id} // 'NO-RESULT NO-RESULT';
  my ($state) = $r =~ /^\S+ (\S+)/;
  my ($by) = $r =~ /by:\s*(.*)$/;
  $by //= ''; $by =~ s/\s+$//;
  my @n = split ' ', $by;
  my $kind = !@n ? '' : (grep { /_refused$/ } @n) >= 2 ? 'refusal rows of the step (shared helper)' : (grep { /_iff$/ } @n) ? 'mirror theorem' : 'named control';
  my $names = join(', ', map { "`$_`" } @n[0 .. ($#n > 1 ? 1 : $#n)]) . ($#n > 1 ? ', …' : '');
  $state = lc $state; $state = 'survived' if $state eq 'survived';
  print "| $id | $edit | $state | " . (@n ? "$kind: $names" : '') . " |\n";
}
