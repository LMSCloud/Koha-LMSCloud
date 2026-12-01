/**
 * Staff ILL requests: the LMSCloud default, completed and per backend request
 * lists, the linked record's title and the handling of unknown requests, on
 * community's ILL module with its Standard backend.
 */

/**
 * Creates a Standard backend ILL request through the REST API.
 *
 * @param {Object} patron
 * @param {string} title
 * @returns {Cypress.Chainable<Object>} the created request
 */
function addRequest(patron, title, extra = []) {
    return cy.task("apiPost", {
        endpoint: "/api/v1/ill/requests",
        body: {
            ill_backend_id: "Standard",
            patron_id: patron.patron_id,
            library_id: patron.library_id,
            extended_attributes: [{ type: "title", value: title }, ...extra],
        },
    });
}

/**
 * Confirms and completes a request through the staff request page.
 *
 * @param {number} ill_request_id
 */
function completeRequest(ill_request_id) {
    cy.visit(
        `/cgi-bin/koha/ill/ill-requests.pl?op=illview&illrequest_id=${ill_request_id}`
    );
    cy.contains("a", "Confirm request").click();
    cy.contains(".btn-primary", "Confirm request").click();
    cy.contains("a", "Mark completed").click();
    cy.task("apiGet", {
        endpoint: `/api/v1/ill/requests?q=${JSON.stringify({ ill_request_id })}`,
    })
        .its("0.status")
        .should("eq", "COMP");
}

/**
 * @returns {Cypress.Chainable<JQuery>} the rows of the ILL requests table
 */
function listRows() {
    return cy.get("#ill-requests tbody tr");
}

describe("LMSCloud ILL requests", () => {
    beforeEach(function () {
        cy.login();
        cy.title().should("eq", "Koha staff interface");
        cy.task("lmsGetSysprefs", { names: ["ILLModule"] }).as("sysprefs");
        cy.set_syspref("ILLModule", 1);
        cy.task("insertSamplePatron").then(objects => {
            cy.wrap(objects).as("objects");
            cy.wrap(`Lmsill${Date.now()}`).as("title");
        });
    });

    afterEach(function () {
        cy.task("lmsDeleteSampleObjects", [this.objects]);
        cy.visit("/cgi-bin/koha/mainpage.pl");
        cy.set_syspref("ILLModule", this.sysprefs.ILLModule);
    });

    it("lists open requests by default and completed ones on request", function () {
        addRequest(this.objects.patron, `${this.title} open`);
        addRequest(this.objects.patron, `${this.title} done`).then(request =>
            completeRequest(request.ill_request_id)
        );

        cy.visit("/cgi-bin/koha/ill/ill-requests.pl");
        cy.get("#hitheader").should("contain", "Details for all open requests");
        cy.get("#illfilter_keyword").type(this.title);
        cy.get("#illfilter_form").submit();
        listRows()
            .should("have.length", 1)
            .and("contain", `${this.title} open`);

        cy.get("#ill-list_closed").click();
        cy.get("#hitheader").should(
            "contain",
            "Details for all completed requests"
        );
        cy.get("#illfilter_keyword").type(this.title);
        cy.get("#illfilter_form").submit();
        listRows()
            .should("have.length", 1)
            .and("contain", `${this.title} done`);
    });

    it("returns to the open requests for an unknown request", function () {
        cy.visit(
            "/cgi-bin/koha/ill/ill-requests.pl?op=illview&illrequest_id=999999999"
        );
        cy.location("pathname").should(
            "eq",
            "/cgi-bin/koha/ill/ill-requests.pl"
        );
        cy.get("#hitheader").should("contain", "Details for all open requests");
    });

    it("restricts the per backend lists of open requests to their backend", function () {
        addRequest(this.objects.patron, `${this.title} open`);
        const open_list = backend =>
            `/cgi-bin/koha/ill/ill-requests.pl?method=illlist&backend=${backend}` +
            "&infilter=status,-not_in,COMP,QUEUED&hitname=Details for all open requests";

        cy.visit(open_list("NoSuchBackend"));
        cy.get("#ill-requests tbody td.dt-empty").should("exist");
        cy.get("#illfilter_keyword").type(this.title);
        cy.get("#illfilter_form").submit();
        cy.get("#ill-requests tbody td.dt-empty").should("exist");

        cy.visit(open_list("Standard"));
        listRows().should("contain", `${this.title} open`);
        cy.get("#illfilter_keyword").type(this.title);
        cy.get("#illfilter_form").submit();
        listRows()
            .should("have.length", 1)
            .and("contain", `${this.title} open`);
    });

    it("shows the title of the linked record", function () {
        // The Standard backend creates a record for book requests only
        addRequest(this.objects.patron, `${this.title} book`, [
            { type: "isbn", value: "9783161484100" },
        ]).then(request => {
            expect(request.biblio_id, "linked record").to.be.a("number");
            cy.wrap(request.biblio_id).as("biblio_id");
        });

        cy.visit("/cgi-bin/koha/ill/ill-requests.pl");
        cy.get("#illfilter_keyword").type(this.title);
        cy.get("#illfilter_form").submit();
        cy.get("@biblio_id").then(biblio_id => {
            listRows()
                .should("have.length", 1)
                .find(`a[href$="detail.pl?biblionumber=${biblio_id}"]`)
                .should("contain", `${this.title} book`);
        });

        cy.get("@biblio_id").then(biblio_id =>
            cy.task("apiDelete", { endpoint: `/api/v1/biblios/${biblio_id}` })
        );
    });

    it("finds requests by the patron's name", function () {
        addRequest(this.objects.patron, `${this.title} open`);

        cy.visit("/cgi-bin/koha/ill/ill-requests.pl");
        cy.get("#illfilter_keyword").type(this.objects.patron.surname);
        cy.get("#illfilter_form").submit();
        listRows().should("contain", `${this.title} open`);
    });
});
