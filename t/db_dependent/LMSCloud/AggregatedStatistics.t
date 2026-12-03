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

use Test::More tests => 1;
use Test::MockModule;

use C4::Context;
use C4::Templates;
use Koha::Database;

use t::lib::Mocks;
use t::lib::TestBuilder;

my $schema  = Koha::Database->new->schema;
my $builder = t::lib::TestBuilder->new;

subtest 'Recalculating a DBS statistic shows the calculated values' => sub {
    plan tests => 1;

    $schema->storage->txn_begin;

    my $dbh = C4::Context->dbh;
    $dbh->do(
        q{INSERT INTO aggregated_statistics (type, name, description, startdate, enddate)
          VALUES ('DBS', 'DBS test', '', '2026-01-01', '2026-12-31')}
    );
    my $id = $dbh->last_insert_id( undef, undef, 'aggregated_statistics', 'id' );

    $builder->build_object( { class => 'Koha::Patrons', value => { dateenrolled => '2026-06-15' } } );

    my $staff = $builder->build_object( { class => 'Koha::Patrons', value => { flags => 1 } } );
    t::lib::Mocks::mock_userenv( { patron => $staff } );

    my $auth = Test::MockModule->new('C4::Auth');
    $auth->mock(
        get_template_and_user => sub {
            my ($params) = @_;
            my $template = C4::Templates::gettemplate( $params->{template_name}, 'intranet', $params->{query} );
            return ( $template, $staff->borrowernumber, undef, {} );
        }
    );

    local $ENV{REQUEST_METHOD} = 'GET';
    local $ENV{QUERY_STRING} =
        "op=cud-dcv_calc&statisticstype=DBS&id=$id&name=DBS%20test&startdate=2026-01-01&enddate=2026-12-31";
    my $output = q{};
    {
        local *STDOUT;
        local *STDERR;
        open STDOUT, '>', \$output    or die $!;
        open STDERR, '>', \my $stderr or die $!;
        do './reports/aggregated_statistics.pl';
        die $@ if $@;
    }

    my ($registrations) = $output =~ m{id="st_pat_new_registrations"[^>]*value="([^"]*)"};
    ok( $registrations && $registrations >= 1, 'New registrations are calculated and shown' )
        or diag( 'value: ' . ( $registrations // 'field not found' ) );

    $schema->storage->txn_rollback;
};
