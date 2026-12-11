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

use Test::More tests => 3;
use Test::NoWarnings;
use Test::Mojo;

use Koha::Cache::Memory::Lite;
use Koha::CirculationRules;
use Koha::Database;
use Koha::Libraries;

use t::lib::Mocks;
use t::lib::TestBuilder;

my $schema  = Koha::Database->new->schema;
my $builder = t::lib::TestBuilder->new;
my $t       = Test::Mojo->new('Koha::REST::V1');

t::lib::Mocks::mock_preference( 'RESTBasicAuth',           1 );
t::lib::Mocks::mock_preference( 'AllowHoldPolicyOverride', 1 );
t::lib::Mocks::mock_preference( 'ReservesControlBranch',   'PatronLibrary' );
t::lib::Mocks::mock_preference( 'IndependentBranches',     0 );
t::lib::Mocks::mock_preference( 'UseBranchTransferLimits', 0 );
t::lib::Mocks::mock_preference( 'NotifyPasswordChange',    0 );

# An item that may only be picked up at its home library, and a patron
# whose own library is another pickup location
sub setup {
    Koha::Libraries->search->update( { pickup_location => 0 } );
    my $item_library   = $builder->build_object( { class => 'Koha::Libraries', value => { pickup_location => 1 } } );
    my $patron_library = $builder->build_object( { class => 'Koha::Libraries', value => { pickup_location => 1 } } );

    my $itemtype = $builder->build_object( { class => 'Koha::ItemTypes', value => { bookable => 1 } } );
    Koha::CirculationRules->set_rule(
        {
            branchcode => undef,
            itemtype   => $itemtype->itemtype,
            rule_name  => 'hold_fulfillment_policy',
            rule_value => 'homebranch',
        }
    );

    my $biblio = $builder->build_sample_biblio;
    my $item   = $builder->build_sample_item(
        {
            biblionumber => $biblio->id,
            homebranch   => $item_library->id,
            itype        => $itemtype->itemtype,
            bookable     => 1,
        }
    );

    my $patron = $builder->build_object(
        { class => 'Koha::Patrons', value => { branchcode => $patron_library->id, flags => 0 } } );
    $patron->set_password( { password => 'thePassword123', skip_validation => 1 } );

    Koha::Cache::Memory::Lite->flush();

    return {
        biblio         => $biblio,
        item           => $item,
        patron         => $patron,
        item_library   => $item_library,
        patron_library => $patron_library,
    };
}

subtest 'Staff route offers the override libraries' => sub {
    plan tests => 5;

    $schema->storage->txn_begin;

    my $data      = setup();
    my $librarian = $builder->build_object( { class => 'Koha::Patrons', value => { flags => 0 } } );
    $builder->build(
        {
            source => 'UserPermission',
            value  => { borrowernumber => $librarian->id, module_bit => 6, code => 'place_holds' },
        }
    );
    $librarian->set_password( { password => 'thePassword123', skip_validation => 1 } );

    my $credentials = $librarian->userid . ':thePassword123';
    $t->get_ok( "//$credentials@/api/v1/biblios/"
            . $data->{biblio}->id
            . '/pickup_locations?_order_by=name&patron_id='
            . $data->{patron}->id )->status_is(200);

    my %by_library = map { $_->{library_id} => $_ } @{ $t->tx->res->json };
    is_deeply(
        [ sort keys %by_library ],
        [ sort ( $data->{item_library}->id, $data->{patron_library}->id ) ],
        'Both pickup libraries are listed'
    );
    ok(
        $by_library{ $data->{patron_library}->id }->{needs_override},
        'The library the rules exclude needs an override'
    );
    ok( !$by_library{ $data->{item_library}->id }->{needs_override}, 'The item library needs no override' );

    $schema->storage->txn_rollback;
};

subtest 'Public route offers only the libraries the rules allow' => sub {
    plan tests => 4;

    $schema->storage->txn_begin;

    my $data        = setup();
    my $credentials = $data->{patron}->userid . ':thePassword123';
    $t->get_ok( "//$credentials@/api/v1/public/biblios/"
            . $data->{biblio}->id
            . '/pickup_locations?_order_by=name&patron_id='
            . $data->{patron}->id )->status_is(200);

    my $locations = $t->tx->res->json;
    is_deeply(
        [ map { $_->{library_id} } @{$locations} ],
        [ $data->{item_library}->id ],
        'Only the item library is offered, not the patron library'
    );
    is_deeply( $locations->[0]->{pickup_items}, [ $data->{item}->id ], 'The item is pickable there' );

    $schema->storage->txn_rollback;
};
