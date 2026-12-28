#!/usr/bin/perl
# usage: gen-table.pl SCRIPT RESULTS... ; the markdown table of a campaign, the last result per id winning.
# A result line is `ID SURVIVED ...`, or `ID WORD ... evidence: File.decl [kind,role,stage.round] ...` (one.sh says the words); a line of the script
# is `mu ID FILE OLD NEW...`, or `mu ID CONTROL FILE OLD NEW...` when the campaign names its controls.
# A mutant is killed independently when a leaf declaration fails by evaluation-false (a concrete
# observation judged the other way) or a *_iff mirror theorem fails; a failing helper, or a proof
# that breaks without a false evaluation, is listed apart and is not a kill. A declaration that states the edited
# guard (role `states`) and whose proof breaks is a weaker kill, reported as its own class.
use strict; use warnings; use utf8;
binmode(STDOUT, ':utf8');
my $script = shift; my %res;
# Edits argued equivalent whose build nevertheless broke: the evidence records a failure, the argument says the statement is unchanged.
my %equivalent = ('A4-burn' => 1);
for my $f (@ARGV) { open my $h, '<:utf8', $f or die "$f: $!"; while (<$h>) { chomp; my ($id) = split ' '; $res{$id} = $_ if $id } close $h }
# What an edit that changes nothing also reports is evidence of nothing: the campaign's own control names it.
my %noise = map { $_ => 1 } (($res{'nothing-changed'} // '') =~ /(\S+) \[/g);
open my $s, '<:utf8', $script or die;
print "| id | the edit | result | independent kill | other failures, not counted |\n|---|---|---|---|---|\n";
my %count;
while (my $line = <$s>) {
  next unless $line =~ /^m[mui]? (\S+) (?:\S+ )?(\S+) (['"])(.*?)\3 (['"])(.*?)\5(?:\s+\S+ (['"]).*?\7 (['"]).*?\8)?\s*$/s;
  my ($id, $file, $q, $old, $q2, $new) = ($1, $2, $3, $4, $5, $6);
  my $p = 0;
  $p++ while $p < length($old) && $p < length($new) && substr($old, $p, 1) eq substr($new, $p, 1);
  my $x = 0;
  $x++ while $x < length($old) - $p && $x < length($new) - $p && substr($old, -1 - $x, 1) eq substr($new, -1 - $x, 1);
  $p-- while $p > 0 && substr($old, $p - 1, 1) =~ /[\w.]/ && ($p < length($old) && substr($old, $p, 1) =~ /[\w.]/ || $p < length($new) && substr($new, $p, 1) =~ /[\w.]/);
  $x-- while $x > 0 && substr($old, length($old) - $x, 1) =~ /[\w.]/ && substr($old, length($old) - $x - 1, 1) =~ /[\w.]/;
  my $o = substr($old, $p, length($old) - $p - $x);
  my $n = substr($new, $p, length($new) - $p - $x);
  for ($o, $n) { s/¶/ /g; s/\s+/ /g; s/^\s+|\s+$//g; s/\|/\\|/g }
  $o = substr($o, 0, 70) . '…' if length($o) > 70;
  $n = substr($n, 0, 40) . '…' if length($n) > 40;
  my $edit = "`$o` → " . ($n eq '' ? '(nothing)' : "`$n`");
  $edit .= ' (and its mirror)' if $line =~ /^m (\S+) (\S+) (['"]).*?\3 (['"]).*?\4 \S+ /s;
  my $r = $res{$id};
  unless (defined $r) { print "| $id | $edit | NO RESULT | | |\n"; $count{'no result'}++; next }
  my ($state) = $r =~ /^\S+ (\S+)/;
  if ($state eq 'NOT-RUN' || $state eq 'NOT-APPLIED') { print "| $id | $edit | NO RESULT | | |\n"; $count{'no result'}++; next }
  if ($state eq 'SURVIVED') { print "| $id | $edit | survived | | |\n"; $count{survived}++; next }
  if ($state eq 'NOT-KILLED') { print "| $id | $edit | not killed: the named control holds | | |\n"; $count{'not killed'}++; next }
  if ($equivalent{$id}) { my ($ev0) = $r =~ /evidence:\s*(.*)$/; $ev0 //= ''; $ev0 =~ s/ \[[\w,.-]+\]//g; print "| $id | $edit | equivalent edit; only the build broke | | $ev0 |\n"; $count{'equivalent edit (build broke only)'}++; next }
  my ($ev) = $r =~ /evidence:\s*(.*)$/; $ev //= '';
  my (@indep, @headline, @other);
  while ($ev =~ /(\S+) \[([\w-]+),(\w+),(\w)\.(\d+)\]/g) {
    my ($decl, $kind, $role, $stage, $round) = ($1, $2, $3, $4, $5);
    next if $noise{$decl};
    my $short = "`$decl`";
    if ($decl =~ /_iff$/) { push @indep, "$short (mirror theorem)" }
    elsif ($role eq 'states') { push @headline, "$short (states the edited guard; its proof no longer goes through)" }
    elsif ($role eq 'leaf' && $kind eq 'evaluation-false') {
      my $what = $decl =~ /^(Controls|GuardControls|PaymentControls)\./ ? 'control' : $decl =~ /Refusals\./ ? 'refusal row' : 'theorem';
      push @indep, "$short ($what)";
    } else { push @other, "$short ($kind, $role)" }
  }
  my $k = @indep ? 'killed' : @headline ? 'killed by the theorem that states the edited guard only' : 'not independently killed';
  @indep = sort { ($a =~ /Controls\./ ? 0 : 1) <=> ($b =~ /Controls\./ ? 0 : 1) } @headline unless @indep;
  $count{$k}++;
  my $i = join(', ', @indep[0 .. ($#indep > 2 ? 2 : $#indep)]) . ($#indep > 2 ? ', …' : '');
  my $t = join(', ', @other[0 .. ($#other > 1 ? 1 : $#other)]) . ($#other > 1 ? ', …' : '');
  print "| $id | $edit | $k | $i | $t |\n";
}
print STDERR join(', ', map { "$_: $count{$_}" } sort keys %count), "\n";
