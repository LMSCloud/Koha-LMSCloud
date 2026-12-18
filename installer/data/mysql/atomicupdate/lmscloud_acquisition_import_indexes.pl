use Modern::Perl;
use Koha::Installer::Output qw(say_info say_success);

# Indizes für die Log-Anzeige der Importe der ekz-Schnittstelle
# (tools/acquisition-import-viewer.pl, /api/v1/acquisitionimports).
#
# Das Update kann beliebig oft laufen: Ein Index wird nur angelegt, wenn die
# Tabelle existiert und noch kein Index mit derselben ersten Spalte besteht,
# gleich unter welchem Namen. So stört auch ein von Hand angelegter Index nicht.

return {
    bug_number  => "",
    description => "Add indexes that speed up the log of ekz acquisition imports",
    up          => sub {
        my ($args) = @_;
        my ( $dbh, $out ) = @$args{qw(dbh out)};

        # Liefert wahr, wenn ein Index der Tabelle mit der Spalte beginnt.
        my $leading_index_exists = sub {
            my ( $table, $column ) = @_;
            my ($count) = $dbh->selectrow_array(
                q{
                    SELECT COUNT(*)
                    FROM information_schema.STATISTICS
                    WHERE TABLE_SCHEMA = DATABASE()
                      AND TABLE_NAME   = ?
                      AND COLUMN_NAME  = ?
                      AND SEQ_IN_INDEX = 1
                }, undef, $table, $column
            );
            return $count;
        };

        my @indexes = (
            [ 'acquisition_import', 'ai_object_number',    'object_number',    '`object_number`(191)' ],
            [ 'acquisition_import', 'ai_object_reference', 'object_reference', '`object_reference`' ],
            [ 'acquisition_import', 'ai_rec_type',         'rec_type',         '`rec_type`' ],
            [ 'acquisition_import', 'ai_object_date',      'object_date',      '`object_date`' ],
            [ 'acquisition_import', 'ai_processingtime',   'processingtime',   '`processingtime`' ],
            [ 'aqbasket',           'aqbasket_basketname', 'basketname',       '`basketname`' ],
            [ 'aqinvoices',         'aqinvoices_invoicenumber', 'invoicenumber', '`invoicenumber`(191)' ],
        );

        for my $index (@indexes) {
            my ( $table, $name, $column, $definition ) = @$index;

            next unless TableExists($table) && column_exists( $table, $column );

            if ( $leading_index_exists->( $table, $column ) || index_exists( $table, $name ) ) {
                say_info( $out, "Index on '$table.$column' already exists" );
                next;
            }

            $dbh->do("ALTER TABLE `$table` ADD INDEX `$name` ($definition)");
            say_success( $out, "Added index '$name' on '$table.$column'" );
        }
    },
};
