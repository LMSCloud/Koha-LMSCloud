package Koha::REST::V1::AcquisitionImports;

# Copyright 2026 LMSCloud GmbH
# License: GPL-3.0-or-later

=head1 NAME

Koha::REST::V1::AcquisitionImports - REST API Controller für Acquisition-Import-Tabellen

=head1 DESCRIPTION

Stellt Lesezugriff auf die Tabellen C<acquisition_import> und
C<acquisition_import_objects> über die Koha REST API bereit.

Endpunkte (nach Registrierung in swagger.json):

    GET /api/v1/acquisitionimports
    GET /api/v1/acquisitionimports/{id}
    GET /api/v1/acquisitionimports/objects
    GET /api/v1/acquisitionimports/objects/{id}

=cut

use Modern::Perl;
use Mojo::Base 'Mojolicious::Controller';

use C4::Context;
use Scalar::Util qw(looks_like_number);

# ---------------------------------------------------------------------------
# Interne Hilfsmethoden
# ---------------------------------------------------------------------------

# Spalten einer Tabelle aus INFORMATION_SCHEMA ermitteln.
# Wird gecacht, damit SHOW COLUMNS nicht bei jedem Request neu läuft.
my %_col_cache;

sub _columns {
    my ( $self, $table ) = @_;
    return $_col_cache{$table} if exists $_col_cache{$table};

    my $dbh = C4::Context->dbh;
    my $sth = $dbh->prepare( 'SHOW COLUMNS FROM `' . $table . '`' );
    $sth->execute;
    my @cols = map { $_->[0] } @{ $sth->fetchall_arrayref };
    $_col_cache{$table} = \@cols;
    return \@cols;
}

# Generische List-Implementierung für eine Tabelle.
# Unterstützt: Pagination (_page, _per_page), Volltextsuche (q),
# Sortierung (_order_by: +col / -col), optionale Zusatzfilter (key => value).
#
# Sonderoptionen:
#   _extra_select  – zusätzliche Ausdrücke für die SELECT-Liste
#   _skip_columns  – Spalten, die nicht geladen und nicht durchsucht werden
#                    (z.B. der große Longtext 'payload'); sie bleiben in
#                    'columns', damit die Tabelle ihre Spalte behält
sub _list {
    my ( $self, $table, %opts_and_filter ) = @_;

    # Sonderoptionen herausziehen (kein Spaltenname, kein Filter)
    my $extra_select = delete $opts_and_filter{_extra_select} // '';
    my %skip         = map { $_ => 1 } @{ delete $opts_and_filter{_skip_columns} // [] };
    my %extra_filter = %opts_and_filter;

    my $dbh      = C4::Context->dbh;
    my $page     = int( $self->param('_page')     // 1 );
    my $per_page = int( $self->param('_per_page') // 25 );
    my $q        = $self->param('q')         // '';
    my $order_by = $self->param('_order_by') // '+id';

    # Plausibilitätsgrenzen
    $page     = 1   if $page < 1;
    $per_page = 1   if $per_page < 1;
    $per_page = 500 if $per_page > 500;

    my $offset  = ( $page - 1 ) * $per_page;
    my $columns = $self->_columns($table);

    unless (@$columns) {
        return $self->render(
            status  => 404,
            openapi => { error => "Tabelle '$table' nicht gefunden oder hat keine Spalten." }
        );
    }

    # Nur die Spaltennamen (zum Aufbau der Tabelle im Browser), ohne Abfrage der Daten
    if ( $self->param('_columns_only') ) {
        return $self->render(
            status  => 200,
            openapi => {
                total   => 0,         filtered => 0, page => 1, per_page => $per_page,
                columns => $columns, data     => []
            }
        );
    }

    my @loaded_columns = grep { !$skip{$_} } @$columns;

    # WHERE aufbauen
    my ( @conditions, @params );

    # Volltextsuche
    if ( $q ne '' ) {
        push @conditions, '(' . join( ' OR ', map { "`$_` LIKE ?" } @loaded_columns ) . ')';
        push @params, ("%$q%") x scalar @loaded_columns;
    }

    # Zusatzfilter
    for my $key ( sort keys %extra_filter ) {

        # Datumsfilter vergleichen die Spalte direkt statt DATE(`spalte`),
        # damit ein Index auf der Spalte genutzt werden kann.

        # Datumsbereich: _date_from_<spalte> → `spalte` >= 'YYYY-MM-DD'
        if ( $key =~ /^_date_from_(.+)$/ ) {
            my $col = $1;
            my $val = $extra_filter{$key};
            next unless defined $val && $val =~ /^\d{4}-\d{2}-\d{2}$/;
            next unless grep { $_ eq $col } @$columns;
            push @conditions, "`$col` >= ?";
            push @params,     $val;
            next;
        }

        # Datumsbereich: _date_to_<spalte> → `spalte` < 'YYYY-MM-DD' + 1 Tag
        if ( $key =~ /^_date_to_(.+)$/ ) {
            my $col = $1;
            my $val = $extra_filter{$key};
            next unless defined $val && $val =~ /^\d{4}-\d{2}-\d{2}$/;
            next unless grep { $_ eq $col } @$columns;
            push @conditions, "`$col` < ? + INTERVAL 1 DAY";
            push @params,     $val;
            next;
        }

        # Datumsfilter: _date_<spalte> → ganzer Tag 'YYYY-MM-DD'
        if ( $key =~ /^_date_(.+)$/ ) {
            my $col = $1;
            my $val = $extra_filter{$key};
            next unless defined $val && $val =~ /^\d{4}-\d{2}-\d{2}$/;
            next unless grep { $_ eq $col } @$columns;                   # Injection-Schutz
            push @conditions, "`$col` >= ? AND `$col` < ? + INTERVAL 1 DAY";
            push @params,     $val, $val;
            next;
        }
        my $val = $extra_filter{$key};
        next unless defined $val && $val ne '';
        next unless grep { $_ eq $key } @$columns;    # Injection-Schutz
        if ( index( $val, '%' ) >= 0 ) {
            push @conditions, "`$key` LIKE ?";
        } else {
            push @conditions, "`$key` = ?";
        }
        push @params, $val;
    }

    my $where = @conditions ? 'WHERE ' . join( ' AND ', @conditions ) : '';

    # Sortierung parsen
    my ( $ord_dir, $ord_col ) = ( 'ASC', $columns->[0] );
    if ( $order_by =~ /^([+-])(.+)$/ ) {
        $ord_dir = $1 eq '-' ? 'DESC' : 'ASC';
        $ord_col = $2;
    }

    # Spaltenname gegen bekannte Spalten prüfen; nach ausgelassenen Spalten
    # (Longtext) wird nicht sortiert.
    $ord_col = $columns->[0] unless grep { $_ eq $ord_col } @loaded_columns;

    # Zählabfragen: ohne Filter ist die Gesamtzahl auch die gefilterte Zahl
    my ($total) = $dbh->selectrow_array("SELECT COUNT(*) FROM `$table`");
    my ($filtered) =
        $where
        ? $dbh->selectrow_array( "SELECT COUNT(*) FROM `$table` $where", undef, @params )
        : ($total);

    # Daten holen
    my $select = join( ', ', map { "`$table`.`$_`" } @loaded_columns );
    my $rows   = $dbh->selectall_arrayref(
        "SELECT $select$extra_select FROM `$table` $where ORDER BY `$ord_col` $ord_dir LIMIT ? OFFSET ?",
        { Slice => {} },
        @params, $per_page, $offset
    );

    return $self->render(
        status  => 200,
        openapi => {
            total    => $total + 0,
            filtered => $filtered + 0,
            page     => $page,
            per_page => $per_page,
            columns  => $columns,
            data     => $rows,
        }
    );
}

# ---------------------------------------------------------------------------
# Endpunkte: acquisition_import
# ---------------------------------------------------------------------------

=head2 list

    GET /api/v1/acquisitionimports

=cut

sub list {
    my $c = shift->openapi->valid_input or return;

    my $columns = $c->_columns('acquisition_import');

    # _distinct-Modus: gibt eindeutige Werte einer Spalte zurück (für Dropdown-Filter)
    my $distinct_col = $c->param('_distinct');
    if ($distinct_col) {
        return $c->render( status => 400, openapi => { error => 'Ungültige Spalte' } )
            unless grep { $_ eq $distinct_col } @$columns;
        my $dbh = C4::Context->dbh;
        my $vals =
            $dbh->selectcol_arrayref( "SELECT DISTINCT `$distinct_col` FROM acquisition_import"
                . " WHERE `$distinct_col` IS NOT NULL AND `$distinct_col` != ''"
                . " ORDER BY `$distinct_col`" );
        return $c->render( status => 200, openapi => { values => $vals || [] } );
    }

    my %filter;

    # Spaltenfilter: jeden Request-Param der einem Spaltennamen entspricht übernehmen
    for my $col (@$columns) {
        my $val = $c->param($col);
        $filter{$col} = $val if defined $val && $val ne '';
    }

    # Datumsbereich-Parameter weitergeben
    for my $col (@$columns) {
        for my $pfx ( '_date_from_', '_date_to_' ) {
            my $key = $pfx . $col;
            my $val = $c->param($key);
            $filter{$key} = $val if defined $val && $val ne '';
        }
    }

    # Correlated subqueries: invoiceid für Rechnungszeilen + basketno für EKZ-Bestellformate.
    # Jede Unterabfrage steht in einem CASE, der sie nur für die passenden
    # Objektarten ausführt, und sucht über einen Index (aqinvoices.invoicenumber,
    # aqbasket.basketname, acquisition_import.object_number).
    # invID<nr>: EKZ speichert in aqinvoices nur die nackte Zahl, daher Prefix abstreifen.
    # payload wird nicht mitgeladen; has_payload sagt, ob es einen gibt. Der Browser
    # holt ihn erst beim Anzeigen über GET /acquisitionimports/{id}.
    $filter{_skip_columns} = ['payload'];
    $filter{_extra_select} =
          q{, (`payload` <> '') AS has_payload}
        . q{, CASE WHEN object_type = 'invoice' OR object_number LIKE 'invID%' THEN}
        . q{   (SELECT invoiceid FROM aqinvoices WHERE invoicenumber =}
        . q{     CASE WHEN object_number LIKE 'invID%' THEN SUBSTRING(object_number,6) ELSE object_number END}
        . q{    LIMIT 1)}
        . q{  END AS invoiceid}
        . q{, COALESCE(}
        . q{    CASE WHEN object_number LIKE 'sto.%' OR object_number LIKE 'ser.%'}
        . q{           OR object_number LIKE 'delID%' OR object_number LIKE 'invID%' THEN}
        . q{     (SELECT basketno FROM aqbasket WHERE basketname =}
        . q{       CASE}
        . q{         WHEN object_number LIKE 'sto.%'  THEN CONCAT('S-', object_number)}
        . q{         WHEN object_number LIKE 'ser.%'  THEN CONCAT('F-', object_number)}
        . q{         WHEN object_number LIKE 'delID%' THEN CONCAT('L-', SUBSTRING(object_number,6), '/L-', SUBSTRING(object_number,6))}
        . q{         WHEN object_number LIKE 'invID%' THEN CONCAT('R-', SUBSTRING(object_number,6), '/R-', SUBSTRING(object_number,6))}
        . q{       END LIMIT 1)}
        . q{    END,}
        . q{    CASE WHEN object_type = 'delivery' THEN}
        . q{     (SELECT MAX(basketno) FROM aqbasket}
        . q{      WHERE basketname LIKE CONCAT('L-', object_number, '/%'))}
        . q{    END,}
        . q{    CASE WHEN object_type = 'delivery' THEN}
        . q{     (SELECT aqo2.basketno}
        . q{      FROM acquisition_import ai2}
        . q{      JOIN acquisition_import_objects ao2 ON ao2.acquisition_import_id = ai2.object_reference}
        . q{      JOIN aqorders_items aqoi2 ON aqoi2.itemnumber = ao2.koha_object_id}
        . q{      JOIN aqorders aqo2 ON aqo2.ordernumber = aqoi2.ordernumber}
        . q{      WHERE ai2.object_number = acquisition_import.object_number}
        . q{        AND ai2.rec_type = 'item'}
        . q{        AND ao2.koha_object = 'item'}
        . q{      LIMIT 1)}
        . q{    END}
        . q{  ) AS basketno};

    return $c->_list( 'acquisition_import', %filter );
}

=head2 get

    GET /api/v1/acquisitionimports/{id}

=cut

sub get {
    my $c   = shift->openapi->valid_input or return;
    my $id  = $c->param('id');
    my $dbh = C4::Context->dbh;

    my $row = $dbh->selectrow_hashref(
        'SELECT * FROM `acquisition_import` WHERE id = ?',
        undef, $id
    );

    return $row
        ? $c->render( status => 200, openapi => $row )
        : $c->render( status => 404, openapi => { error => 'Datensatz nicht gefunden' } );
}

# ---------------------------------------------------------------------------
# Endpunkte: acquisition_import_objects
# ---------------------------------------------------------------------------

=head2 list_objects

    GET /api/v1/acquisitionimports/objects

=cut

sub list_objects {
    my $c = shift->openapi->valid_input or return;

    my %filter;
    my $import_id = $c->param('import_id');
    $filter{acquisition_import_id} = $import_id if defined $import_id && $import_id ne '';

    return $c->_list( 'acquisition_import_objects', %filter );
}

=head2 get_object

    GET /api/v1/acquisitionimports/objects/{id}

=cut

sub get_object {
    my $c   = shift->openapi->valid_input or return;
    my $id  = $c->param('id');
    my $dbh = C4::Context->dbh;

    my $row = $dbh->selectrow_hashref(
        'SELECT * FROM `acquisition_import_objects` WHERE id = ?',
        undef, $id
    );

    return $row
        ? $c->render( status => 200, openapi => $row )
        : $c->render( status => 404, openapi => { error => 'Datensatz nicht gefunden' } );
}

# ---------------------------------------------------------------------------
# Endpunkt: JOIN-Ansicht (acquisition_import + objects + biblio + items)
# ---------------------------------------------------------------------------

=head2 list_joined

    GET /api/v1/acquisitionimports/joined

Liefert acquisition_import LEFT JOIN acquisition_import_objects LEFT JOIN biblio
LEFT JOIN biblio_metadata LEFT JOIN items – angereichert mit Titel, Autor,
Verlag, Jahr und Barcode aus den Koha-Tabellen.

Parameter:
  import_id  – filtert auf eine bestimmte acquisition_import.id
  _page, _per_page, q, _order_by – wie bei den anderen Endpunkten

=cut

sub list_joined {
    my $c = shift->openapi->valid_input or return;

    my $dbh           = C4::Context->dbh;
    my $page          = int( $c->param('_page')     // 1 );
    my $per_page      = int( $c->param('_per_page') // 25 );
    my $q             = $c->param('q')         // '';
    my $order_by      = $c->param('_order_by') // '+ai.id';
    my $object_number = $c->param('object_number');

    $page     = 1   if $page < 1;
    $per_page = 1   if $per_page < 1;
    $per_page = 500 if $per_page > 500;
    my $offset = ( $page - 1 ) * $per_page;

    my %valid_order_cols = (
        id                 => 'ai.id',
        vendor_id          => 'ai.vendor_id',
        object_type        => 'ai.object_type',
        rec_type           => 'ai.rec_type',
        object_number      => 'ai.object_number',
        object_item_number => 'ai.object_item_number',
        processingtime     => 'ai.processingtime',
        processingstate    => 'ai.processingstate',
        koha_object_id     => 'ao.koha_object_id',
        title              => 'b.title',
        datecreated        => 'b.datecreated',
        barcode            => 'i.barcode',
    );

    my $join_clause = q{
        FROM acquisition_import ai
        LEFT JOIN acquisition_import_objects ao
               ON ai.id = ao.acquisition_import_id
        LEFT JOIN biblio b
               ON ao.koha_object_id = b.biblionumber
        LEFT JOIN biblio_metadata AS meta
               ON ao.koha_object_id = meta.biblionumber
              AND ao.koha_object = 'title'
        LEFT JOIN items AS i
               ON ao.koha_object_id = i.itemnumber
              AND ao.koha_object = 'item'
        LEFT JOIN aqorders_items aqoi
               ON aqoi.itemnumber = i.itemnumber
        LEFT JOIN aqorders aqo
               ON aqo.ordernumber = aqoi.ordernumber
        LEFT JOIN aqinvoices inv
               ON inv.invoicenumber =
                  CASE WHEN ai.object_number LIKE 'invID%'
                       THEN SUBSTRING(ai.object_number,6)
                       ELSE ai.object_number
                  END
              AND (ai.object_type = 'invoice' OR ai.object_number LIKE 'invID%')
        LEFT JOIN aqbasket bsk
               ON bsk.basketname =
                  CASE
                    WHEN ai.object_number LIKE 'sto.%'  THEN CONCAT('S-', ai.object_number)
                    WHEN ai.object_number LIKE 'ser.%'  THEN CONCAT('F-', ai.object_number)
                    WHEN ai.object_number LIKE 'delID%' THEN CONCAT('L-', SUBSTRING(ai.object_number,6), '/L-', SUBSTRING(ai.object_number,6))
                    WHEN ai.object_number LIKE 'invID%' THEN CONCAT('R-', SUBSTRING(ai.object_number,6), '/R-', SUBSTRING(ai.object_number,6))
                    WHEN ai.object_type  = 'delivery'   THEN CONCAT('L-', ai.object_number, '/L-', ai.object_number)
                    ELSE NULL
                  END
        LEFT JOIN acquisition_import_objects ao_ref_title
               ON ao_ref_title.acquisition_import_id = ai.object_reference
              AND ao_ref_title.koha_object = 'title'
        LEFT JOIN acquisition_import_objects ao_ref_item
               ON ao_ref_item.acquisition_import_id = ai.object_reference
              AND ao_ref_item.koha_object = 'item'
        LEFT JOIN items i_ref
               ON i_ref.itemnumber = ao_ref_item.koha_object_id
        LEFT JOIN aqorders_items aqoi_ref
               ON aqoi_ref.itemnumber = ao_ref_item.koha_object_id
        LEFT JOIN aqorders aqo_ref
               ON aqo_ref.ordernumber = aqoi_ref.ordernumber
        LEFT JOIN biblio b_extra
               ON b_extra.biblionumber = COALESCE(
                      ao_ref_title.koha_object_id,
                      i_ref.biblionumber
                  )
        LEFT JOIN biblio_metadata meta_extra
               ON meta_extra.biblionumber = b_extra.biblionumber
    };

    # Kein object_number übergeben → leeres Ergebnis (noch keine Auswahl im Master)
    unless ( defined $object_number && $object_number ne '' ) {
        my @empty_cols = qw(id vendor_id object_type rec_type object_number object_item_number
            processingtime processingstate koha_object_id
            title author publisher year datecreated barcode item_timestamp);
        return $c->render(
            status  => 200,
            openapi => {
                total   => 0,            filtered => 0, page => 1, per_page => $per_page,
                columns => \@empty_cols, data     => []
            }
        );
    }

    my ( @conditions, @params );

    push @conditions, 'ai.object_number = ?';
    push @params,     $object_number;

    if ( $q ne '' ) {
        my @search_cols = qw(
            ai.vendor_id ai.object_type ai.rec_type
            ai.object_number ai.processingstate b.title i.barcode
        );
        push @conditions, '(' . join( ' OR ', map { "$_ LIKE ?" } @search_cols ) . ')';
        push @params, ("%$q%") x scalar @search_cols;
    }

    my $where = @conditions ? 'WHERE ' . join( ' AND ', @conditions ) : '';

    my $ord_sql = 'ai.id ASC';
    if ( $order_by =~ /^([+-])(.+)$/ ) {
        my ( $dir, $col ) = ( $1 eq '-' ? 'DESC' : 'ASC', $2 );
        $ord_sql = $valid_order_cols{$col} . ' ' . $dir
            if exists $valid_order_cols{$col};
    }

    my ($total) =
        $dbh->selectrow_array( "SELECT COUNT(*) $join_clause WHERE ai.object_number = ?", undef, $object_number );
    my ($filtered) =
        $q ne ''
        ? $dbh->selectrow_array( "SELECT COUNT(*) $join_clause $where", undef, @params )
        : ($total);

    my $rows = $dbh->selectall_arrayref(
        qq{
        SELECT
            ai.id,
            ai.vendor_id,
            ai.object_type,
            ai.rec_type,
            ai.object_number,
            ai.object_item_number,
            ai.processingtime,
            ai.processingstate,
            COALESCE(ao.koha_object_id,
                     ao_ref_item.koha_object_id,
                     ao_ref_title.koha_object_id)         AS koha_object_id,
            COALESCE(b.title,        b_extra.title)       AS title,
            COALESCE(
                ExtractValue(meta.metadata,      '//datafield[\@tag="245"]/subfield[\@code="c"]'),
                ExtractValue(meta_extra.metadata,'//datafield[\@tag="245"]/subfield[\@code="c"]')
            ) AS author,
            COALESCE(
                ExtractValue(meta.metadata,      '//datafield[\@tag="264"]/subfield[\@code="b"]'),
                ExtractValue(meta_extra.metadata,'//datafield[\@tag="264"]/subfield[\@code="b"]')
            ) AS publisher,
            COALESCE(
                ExtractValue(meta.metadata,      '//datafield[\@tag="264"]/subfield[\@code="c"]'),
                ExtractValue(meta_extra.metadata,'//datafield[\@tag="264"]/subfield[\@code="c"]')
            ) AS year,
            COALESCE(b.datecreated, b_extra.datecreated) AS datecreated,
            COALESCE(i.barcode,     i_ref.barcode)          AS barcode,
            COALESCE(i.timestamp,   i_ref.timestamp)        AS item_timestamp,
            COALESCE(i.biblionumber,i_ref.biblionumber)     AS item_biblionumber,
            b_extra.biblionumber AS resolved_biblionumber,
            COALESCE(
                aqo.basketno,
                bsk.basketno,
                aqo_ref.basketno,
                (SELECT aqo3.basketno
                 FROM acquisition_import ai3
                 JOIN acquisition_import_objects ao3 ON ao3.acquisition_import_id = ai3.id
                 JOIN aqorders_items aqoi3            ON aqoi3.itemnumber = ao3.koha_object_id
                 JOIN aqorders aqo3                   ON aqo3.ordernumber = aqoi3.ordernumber
                 WHERE ai3.object_number = ai.object_number
                   AND ao3.koha_object = 'item'
                 LIMIT 1),
                CASE WHEN ai.object_type = 'delivery' THEN
                    (SELECT MAX(b2.basketno) FROM aqbasket b2
                     WHERE b2.basketname LIKE CONCAT('L-', ai.object_number, '/%'))
                END
            ) AS basketno,
            inv.invoiceid AS invoiceid
        $join_clause
        $where
        ORDER BY $ord_sql
        LIMIT ? OFFSET ?
    }, { Slice => {} }, @params, $per_page, $offset
    );

    my @columns = qw(
        id vendor_id object_type rec_type object_number object_item_number
        processingtime processingstate koha_object_id
        title author publisher year datecreated barcode item_timestamp
    );

    return $c->render(
        status  => 200,
        openapi => {
            total    => $total + 0,
            filtered => $filtered + 0,
            page     => $page,
            per_page => $per_page,
            columns  => \@columns,
            data     => $rows,
        }
    );
}

1;
