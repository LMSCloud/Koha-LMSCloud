#!/usr/bin/perl

# Copyright 2026 LMSCloud GmbH
#
# This file is part of Koha.
#
# Koha is free software; you can redistribute it and/or modify it
# under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 3 of the License, or
# (at your option) any later version.
#
# Koha is distributed in the hope that it will be useful, but
# WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with Koha; if not, see <https://www.gnu.org/licenses>.

use Modern::Perl;

use Test::More tests => 2;
use Test::NoWarnings;

use C4::Barcodes::ValueBuilder;
use Koha::Database;

use t::lib::TestBuilder;

my $schema  = Koha::Database->new->schema;
my $builder = t::lib::TestBuilder->new;

subtest 'hbyymmincr counts only barcodes of its own form' => sub {
    plan tests => 6;

    $schema->storage->txn_begin;

    my $dbh = C4::Context->dbh;
    $dbh->do(q|DELETE FROM issues|);
    $dbh->do(q|DELETE FROM items|);

    my $alpha   = $builder->build_object( { class => 'Koha::Libraries', value => { branchcode => 'LMSABC' } } );
    my $numeric = $builder->build_object( { class => 'Koha::Libraries', value => { branchcode => '4711' } } );

    my %args = ( year => '2026', mon => '12' );
    my $next = sub { ( C4::Barcodes::ValueBuilder::hbyymmincr::get_barcode( \%args ) )[0] };

    is( $next->(), '26120001', 'No barcodes this month starts at 0001' );

    $builder->build_sample_item( { barcode => 'LMSABC26110133' } );
    is( $next->(), '26120001', 'Last month does not count' );

    # Numeric barcodes of other series that contain the month digits
    $builder->build_sample_item( { barcode => '3261261290' } );
    $builder->build_sample_item( { barcode => '99926126129' } );
    $builder->build_sample_item( { barcode => '9926126129' } );
    is( $next->(), '26120001', 'Numeric barcodes that do not start with a branch code do not count' );

    $builder->build_sample_item( { barcode => 'LMSABC26120004' } );
    is( $next->(), '26120005', 'A letter prefix counts' );

    $builder->build_sample_item( { barcode => '471126120007' } );
    is( $next->(), '26120008', 'A numeric branch code counts' );

    $builder->build_sample_item( { barcode => 'LMSABC261200099' } );
    is( $next->(), '26120008', 'More than four counter digits do not count' );

    $schema->storage->txn_rollback;
};
