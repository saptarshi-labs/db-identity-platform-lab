# db-identity-platform-lab

Personal lab project on Azure. Work in progress.

## About

Database platforms often start with local database users: accounts and passwords created inside each database, sometimes shared and rarely reviewed. The objective of this lab is to move a multi-database platform from local users to central identity and secret management, the way a platform team would do it: find what exists, compare it with the target, fix the gaps, and check again later.

The lab covers:

- MongoDB, PostgreSQL, Neo4j and Redis, running as replicated clusters across two availability zones and a second region
- FixIt, a community helpdesk for an apartment society: residents raise issues (plumbing, electrical, housekeeping, security, maintenance), the facility team assigns them to vendors, and everyone follows them to closure. FixIt uses all four databases and creates its own data model
- Active Directory (LDAP and Kerberos) for identity and HashiCorp Vault for secrets
- Two cycles of discovery, gap analysis and remediation, the second after new local users are added on purpose

FixIt users log in with AD from the start, while FixIt's own database logins begin as local accounts, so the main focus stays on the database layer. The full design is in [docs/architecture.md](docs/architecture.md).

## Target architecture

![Target architecture](docs/images/architecture.svg)

## Tools

Terraform, Azure, PowerShell, Ansible, Ubuntu, Windows Server, MongoDB, PostgreSQL, Neo4j, Redis, HashiCorp Vault, Docker, Python, Django, Prometheus, Grafana.

## Running it

Needs an Azure subscription and a Windows machine with Git, Azure CLI, Terraform 1.15 or later, and PowerShell.

After cloning, open `docs/setup-guide.html` in a browser for the setup steps.

## Notes

All users, data and names in the lab are made up. This project is not connected to any employer or organisation.