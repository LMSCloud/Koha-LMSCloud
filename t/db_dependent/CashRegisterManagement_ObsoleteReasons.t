#!/usr/bin/perl

# This file is part of Koha.
#
# Koha is free software; you can redistribute it and/or modify it
# under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 3 of the License, or
# (at your option) any later version.
#
# Koha is distributed in the hope that it will be useful, but
# WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with Koha; if not, see <https://www.gnu.org/licenses>.

use Modern::Perl;
use Test::More tests => 5;
use Test::NoWarnings;

use t::lib::TestBuilder;

use Koha::Database;
use Koha::Caches;
use Koha::AuthorisedValue;
use Koha::AuthorisedValues;
use Koha::AuthorisedValueCategory;
use Koha::AuthorisedValueCategories;
use Koha::CashRegister::CashRegisterAccounts;

use C4::CashRegisterManagement;

my $schema  = Koha::Database->new->schema;
my $builder = t::lib::TestBuilder->new;

sub setup_reasons {
    my ($category) = @_;

    Koha::AuthorisedValues->search( { category => $category } )->delete;
    Koha::AuthorisedValueCategories->search( { category_name => $category } )->delete;
    Koha::AuthorisedValueCategory->new( { category_name => $category } )->store;

    Koha::AuthorisedValue->new( { category => $category, authorised_value => 'CURRENT', lib => 'Current reason' } )
        ->store;
    Koha::AuthorisedValue->new(
        { category => $category, authorised_value => 'WITHOPAC', lib => 'With OPAC text', lib_opac => 'OPAC text' } )
        ->store;
    Koha::AuthorisedValue->new(
        { category => $category, authorised_value => 'OLD', lib => 'Old reason', lib_opac => '<obsolet>' } )->store;
    Koha::AuthorisedValue->new(
        { category => $category, authorised_value => 'OLD2', lib => 'Old reason 2', lib_opac => ' <OBSOLET> ' } )
        ->store;

    Koha::Caches->get_instance->flush_all;
}

subtest 'isObsoleteReasonLabel' => sub {
    plan tests => 6;

    ok( C4::CashRegisterManagement::isObsoleteReasonLabel('<obsolet>'),     '<obsolet> is obsolete' );
    ok( C4::CashRegisterManagement::isObsoleteReasonLabel(' <Obsolet> '),   'case and whitespace are ignored' );
    ok( !C4::CashRegisterManagement::isObsoleteReasonLabel(undef),          'undef is not obsolete' );
    ok( !C4::CashRegisterManagement::isObsoleteReasonLabel(''),             'empty string is not obsolete' );
    ok( !C4::CashRegisterManagement::isObsoleteReasonLabel('obsolet'),      'obsolet without brackets is not obsolete' );
    ok( !C4::CashRegisterManagement::isObsoleteReasonLabel('<obsolet> x'), 'additional text is not obsolete' );
};

subtest 'isObsoleteReason' => sub {
    plan tests => 13;

    $schema->storage->txn_begin;

    my $cm = C4::CashRegisterManagement->new( 'CPL', 1 );

    foreach my $map ( [ 'PAYOUT', 'CASHREG_PAYOUT' ], [ 'DEPOSIT', 'CASHREG_DEPOSIT' ], [ 'ADJUSTMENT', 'CASHREG_ADJUST' ] )
    {
        my ( $action, $category ) = @$map;
        setup_reasons($category);
        ok( $cm->isObsoleteReason( $action, 'OLD' ),        "$action: obsolete value is rejected" );
        ok( !$cm->isObsoleteReason( $action, 'CURRENT' ),   "$action: value without OPAC text is accepted" );
        ok( !$cm->isObsoleteReason( $action, 'WITHOPAC' ),  "$action: value with other OPAC text is accepted" );
        ok( !$cm->isObsoleteReason( $action, 'UNKNOWN' ),   "$action: unknown value is accepted" );
    }

    ok( !$cm->isObsoleteReason( 'PAYOUT', undef ), 'empty reason is accepted' );

    $schema->storage->txn_rollback;
};

subtest 'isObsoleteReason without category' => sub {
    plan tests => 2;

    $schema->storage->txn_begin;

    my $cm = C4::CashRegisterManagement->new( 'CPL', 1 );

    Koha::AuthorisedValues->search( { category => 'CASHREG_PAYOUT' } )->delete;
    Koha::AuthorisedValueCategories->search( { category_name => 'CASHREG_PAYOUT' } )->delete;

    ok( !$cm->isObsoleteReason( 'PAYOUT', 'OLD' ), 'missing category: any reason is accepted' );
    ok( !$cm->isObsoleteReason( 'CHECKOUT', 'OLD' ), 'action without reason category: any reason is accepted' );

    $schema->storage->txn_rollback;
};

subtest 'getBookableReasons and register functions' => sub {
    plan tests => 8;

    $schema->storage->txn_begin;

    my $cm = C4::CashRegisterManagement->new( 'CPL', 1 );
    setup_reasons('CASHREG_PAYOUT');
    setup_reasons('CASHREG_DEPOSIT');
    setup_reasons('CASHREG_ADJUST');

    my @bookable = sort map { $_->{authorised_value} } @{ $cm->getBookableReasons('CASHREG_PAYOUT') };
    is_deeply( \@bookable, [ 'CURRENT', 'WITHOPAC' ], 'obsolete values are not offered for new bookings' );

    my @all = sort map { $_->{authorised_value} } @{ $cm->getAuthorisedValuesAsList('CASHREG_PAYOUT') };
    is_deeply( \@all, [ 'CURRENT', 'OLD', 'OLD2', 'WITHOPAC' ], 'obsolete values are still resolved for reports' );

    my $count = Koha::CashRegister::CashRegisterAccounts->search->count;

    is( $cm->registerCashPayment( 'CPL', 1, 10, 'test', 'OLD' ), 'OBSOLETE_REASON', 'payout with obsolete reason is rejected' );
    is( $cm->registerCashDeposit( 'CPL', 1, 10, 'test', 'OLD' ), 'OBSOLETE_REASON', 'deposit with obsolete reason is rejected' );
    is( $cm->registerAdjustment( 'CPL', 1, 10, 'test', 'OLD2' ), 'OBSOLETE_REASON', 'adjustment with obsolete reason is rejected' );
    is( Koha::CashRegister::CashRegisterAccounts->search->count, $count, 'nothing was booked' );

    is( $cm->registerCashPayment( 'CPL', 1, 10, 'test', 'CURRENT' ), 0, 'payout with valid reason is not rejected' );
    is( $cm->registerCashDeposit( 'CPL', 1, 10, 'test', undef ),     0, 'deposit without reason is not rejected' );

    $schema->storage->txn_rollback;
};
