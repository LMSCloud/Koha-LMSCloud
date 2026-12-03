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
use Test::MockModule;

use C4::Templates;
use Koha::Database;

use t::lib::Mocks;
use t::lib::TestBuilder;

my $schema  = Koha::Database->new->schema;
my $builder = t::lib::TestBuilder->new;

subtest 'The printed routing slip shows the library' => sub {
    plan tests => 1;

    $schema->storage->txn_begin;

    my $library =
        $builder->build_object( { class => 'Koha::Libraries', value => { branchname => 'Routing library' } } );
    my $item         = $builder->build_sample_item( { library => $library->branchcode } );
    my $subscription = $builder->build_object(
        {
            class => 'Koha::Subscriptions',
            value => { biblionumber => $item->biblionumber, branchcode => $library->branchcode }
        }
    );
    my $staff = $builder->build_object( { class => 'Koha::Patrons', value => { flags => 1 } } );
    t::lib::Mocks::mock_userenv( { patron => $staff } );

    my $auth = Test::MockModule->new('C4::Auth');
    $auth->mock(
        get_template_and_user => sub {
            my ($params) = @_;
            my $template = C4::Templates::gettemplate( $params->{template_name}, 'intranet', $params->{query} );
            return ( $template, $staff->borrowernumber, undef );
        }
    );

    local $ENV{REQUEST_METHOD} = 'GET';
    local $ENV{QUERY_STRING}   = 'op=print&subscriptionid=' . $subscription->subscriptionid . '&issue=1';
    my $output = q{};
    {
        local *STDOUT;
        open STDOUT, '>', \$output or die $!;
        do './serials/routing-preview.pl';
        die $@ if $@;
    }

    like( $output, qr{<h3>Routing library</h3>}, 'Library name of the item is on the slip' );

    $schema->storage->txn_rollback;
};
