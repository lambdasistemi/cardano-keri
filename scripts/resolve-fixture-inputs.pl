#!/usr/bin/env perl
# Join to the graph of a transaction the outputs its inputs, reference inputs and collateral inputs name, as
# the graph of a transaction with resolved inputs holds them (cardano-ledger-rdf 0.7.2.0: docs/vocab/cardano/resolved-datum.md,
# reference-input-resolved.md, address-bytes.md). `cq-rdf body` writes one transaction with its inputs
# unresolved, and the resolver of the wallet is not a command of its own, so the signer fixtures
# (rules/fixtures/signer) are completed here: each output is copied from the graph of the transaction that
# produced it, with its address node, its lovelace, its assets and its datum, and without its index or its
# reference script, which the resolved block does not carry. A resolved input is
# `_:TX_resolvedInputK`, its datum `_:TX_resolvedInputDatumK`; a resolved reference input
# `_:TX_resolvedReferenceInputK`, its datum `_:TX_resolvedReferenceInputDatumK` (K counts from one).
# A resolved collateral input is `_:TX_resolvedCollateralK`, its datum `_:TX_resolvedCollateralDatumK`.
#
# Usage: resolve-fixture-inputs.pl BODY.ttl PRODUCER.ttl... > RESOLVED.ttl
# Every input, reference input and collateral input of BODY whose output one of the producers holds is resolved.
# A reference input whose output none of them holds is an error, so that a missing producer is never a silently
# unresolved reference input; a spent or a collateral input no producer holds is left unresolved and named on
# the standard error (the funding output of a mock chain has no producer).
use strict;
use warnings;

die "usage: $0 BODY.ttl PRODUCER.ttl...\n" unless @ARGV >= 2;
my $body_file = shift @ARGV;

sub slurp {
    my ($file) = @_;
    open my $handle, '<', $file or die "$file: $!\n";
    local $/;
    return <$handle>;
}

# The blocks of a graph, by subject. A block is a paragraph that opens with its subject.
sub blocks {
    my ($text) = @_;
    my %blocks;
    for my $block (split /\n\n+/, $text) {
        next unless $block =~ /^((?:_:|<)\S+)\s/;
        push @{ $blocks{$1} }, $block;
    }
    return \%blocks;
}

my $body = slurp($body_file);
my ($tx) = $body =~ /^<urn:cardano:tx:([0-9a-f]{64})> a cardano:Transaction/m
    or die "$body_file holds no transaction\n";
my %body_blocks = %{ blocks($body) };

my @producers = map {
    my $text = slurp($_);
    my ($id) = $text =~ /^<urn:cardano:tx:([0-9a-f]{64})> a cardano:Transaction/m
        or die "$_ holds no transaction\n";
    { id => $id, blocks => blocks($text) };
} @ARGV;

# The blocks reachable from a node of a producer, the node itself first.
sub closure {
    my ($blocks, $start) = @_;
    my (@order, %seen, @queue);
    @queue = ($start);
    while (@queue) {
        my $node = shift @queue;
        next if $seen{$node}++;
        next unless $blocks->{$node};
        push @order, $node;
        for my $block (@{ $blocks->{$node} }) {
            while ($block =~ /((?:_:[A-Za-z0-9_]+)|<urn:cardano:id:[^>]*>)/g) {
                push @queue, $1;
            }
        }
    }
    return @order;
}

my (@added, %seen_blocks);
for my $subject (sort keys %body_blocks) {
    my ($reference, $k) = $subject =~ /^_:\Q$tx\E_(input|refInput|collateral)(\d+)$/ or next;
    my $input = join "\n", @{ $body_blocks{$subject} };
    next unless $input =~ /a cardano:Input/;
    my ($out_ref) = $input =~ /cardano:txOutRef "([0-9a-f]{64}#\d+)"/
        or die "the input $subject names no output reference\n";
    my ($ptx, $ix) = split /#/, $out_ref;
    my ($producer) = grep { $_->{id} eq $ptx } @producers;
    if (!$producer) {
        die "no producer holds the output of $subject ($out_ref)\n" if $reference eq "refInput";
        warn "left unresolved: $subject ($out_ref), no producer holds it\n";
        next;
    }
    my $output = "<urn:cardano:utxo:$ptx:$ix>";
    my $blocks = $producer->{blocks};
    die "the producer $ptx has no output $ix\n" unless $blocks->{$output};

    my $word = { input => 'resolvedInput', refInput => 'resolvedReferenceInput', collateral => 'resolvedCollateral' }->{$reference};
    my $resolved = "_:${tx}_${word}$k";
    push @added, "_:${tx}_${reference}$k cardano:resolvedTo $resolved .";

    # The output block without its index, its reference script and the witness edges of the producer.
    my $block = join "\n", @{ $blocks->{$output} };
    my @lines = grep { !/cardano:hasIndex |cardano:hasReferenceScript / } split /\n/, $block;
    $block = join "\n", @lines;
    $block =~ s/\Q$output\E/$resolved/;
    $block =~ s/ ;\s*$/ ./;
    my %copy = %$blocks;
    $copy{$output} = [$block];

    my %rename;
    my @copied;
    for my $node (closure(\%copy, $output)) {
        push @copied, @{ $copy{$node} };
    }
    my $text = join "\n\n", @copied;
    my ($datum) = $block =~ /cardano:hasDatum (_:\Q$ptx\E_outputDatum(\d+))/;
    if ($datum) {
        my ($number) = $datum =~ /outputDatum(\d+)$/;
        $text =~ s/_:\Q$ptx\E_outputDatum$number(?!\d)/_:${tx}_${word}Datum$k/g;
        $text =~ s/_:\Q$ptx\E_plutusData_outputDatum$number(?!\d)/_:${tx}_plutusData_${word}Datum$k/g;
    }
    push @added, grep { !$seen_blocks{$_}++ } split /\n\n+/, $text;
}
die "$body_file has no input to resolve\n" unless @added;

$body =~ s/\n*\z/\n/;
print $body, "\n", join("\n\n", @added), "\n";
