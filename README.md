# db-identity-platform-lab

Personal lab project on Azure. Work in progress.

## About

Database platforms often start with local database users: accounts and passwords created inside each database, sometimes shared and rarely reviewed. The objective of this lab is to move a multi-database platform from local users to central identity and secret management, the way a platform team would do it: find what exists, compare it with the target, fix the gaps, and check again later.

The lab covers:

- MongoDB, PostgreSQL, Neo4j and Redis, running as replicated clusters across two availability zones and a second region
- A sample application that uses these databases
- Active Directory (LDAP and Kerberos) for identity and HashiCorp Vault for secrets
- Two cycles of discovery, gap analysis and remediation, the second after new local users are added on purpose

## Target architecture

```mermaid
flowchart TB
    laptop([Admin laptop])

    subgraph main[Azure main region · 2 availability zones]
        pipeline[Pipeline VM<br/><small>automation · deployments</small>]

        subgraph dev[Dev]
            devvm[App + dev databases]
        end

        subgraph uat[UAT]
            app[Application]
            mon[Monitoring]
            db[(MongoDB · PostgreSQL<br/>Neo4j · Redis clusters)]
        end

        subgraph identity[Identity]
            ad[Active Directory<br/><small>LDAP · Kerberos</small>]
            vault[HashiCorp Vault<br/><small>secrets</small>]
        end
    end

    subgraph dr[Azure DR region]
        drdb[(DR node of<br/>each cluster)]
    end

    laptop -->|SSH| pipeline
    pipeline --> devvm
    pipeline --> app
    app --> db
    mon -.-> db
    db -->|authentication| ad
    db -->|secrets| vault
    db -.->|replication| drdb

    classDef ext fill:#eef2f7,stroke:#64748b,color:#1e293b
    classDef mgmtc fill:#dbeafe,stroke:#2563eb,color:#1e3a8a
    classDef idc fill:#ede9fe,stroke:#7c3aed,color:#3b0764
    classDef appc fill:#dcfce7,stroke:#16a34a,color:#14532d
    classDef dbc fill:#fef3c7,stroke:#d97706,color:#78350f
    classDef drc fill:#fee2e2,stroke:#dc2626,color:#7f1d1d

    class laptop ext
    class pipeline mgmtc
    class ad,vault idc
    class devvm,app,mon appc
    class db dbc
    class drdb drc

    style main fill:#f8fafc,stroke:#0ea5e9,stroke-width:2px
    style dr fill:#f8fafc,stroke:#0ea5e9,stroke-width:2px,stroke-dasharray:6 4
    style dev fill:#ffffff,stroke:#cbd5e1
    style uat fill:#ffffff,stroke:#cbd5e1
    style identity fill:#ffffff,stroke:#cbd5e1
```

Only the Pipeline VM is reachable from outside. Every other server is private and managed through it.

## Tools

Terraform, Azure, PowerShell, Ansible, Ubuntu, Windows Server, MongoDB, PostgreSQL, Neo4j, Redis, HashiCorp Vault, Docker, Python, Java, Prometheus, Grafana.

## Running it

Needs an Azure subscription and a Windows machine with Git, Azure CLI, Terraform 1.15 or later, and PowerShell.

After cloning, open `docs/setup-guide.html` in a browser for the setup steps.

## Notes

All users, data and names in the lab are made up. This project is not connected to any employer or organisation.