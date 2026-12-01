/**
 * The staff search results show the cover column when ekz or Onleihe covers
 * are the only cover source, so their covers from MARC 856 appear.
 */

const COVER_SYSPREFS = [
    "EKZCover",
    "DivibibEnabled",
    "AmazonCoverImages",
    "LocalCoverImages",
    "IntranetCoce",
    "SyndeticsEnabled",
    "CustomCoverImages",
];

function expectCoverColumn() {
    search();
    cy.get("#bookbag_form table thead th").should("have.length", 3);
    cy.get("#bookbag_form table tbody tr").each(row => {
        cy.wrap(row).find("td.bookcoverimg").should("have.length", 1);
    });
}

function search() {
    cy.visit("/cgi-bin/koha/catalogue/search.pl?q=the");
    cy.get("#bookbag_form table tbody tr").should("have.length.gt", 1);
}

describe("LMSCloud staff search result covers", () => {
    beforeEach(function () {
        cy.login();
        cy.title().should("eq", "Koha staff interface");
        cy.task("lmsGetSysprefs", { names: COVER_SYSPREFS }).as("sysprefs");
        COVER_SYSPREFS.forEach(name => cy.set_syspref(name, "0"));
    });

    afterEach(function () {
        COVER_SYSPREFS.forEach(name =>
            cy.set_syspref(name, this.sysprefs[name])
        );
    });

    it("shows the cover column with only ekz covers enabled", () => {
        cy.set_syspref("EKZCover", "1");
        expectCoverColumn();
    });

    it("shows the cover column with only Onleihe enabled", () => {
        cy.set_syspref("DivibibEnabled", "1");
        expectCoverColumn();
    });

    it("leaves the cover column out without any cover source", () => {
        search();
        cy.get("#bookbag_form table thead th").should("have.length", 2);
        cy.get("#bookbag_form td.bookcoverimg").should("not.exist");
    });
});
