# Architecture

This document describes the target layout of the lab: environments, network, servers, databases, the application, and the identities that exist at the start. Terraform and Ansible are built from it, so a change here comes first, then the code.

## 1. Purpose and scope

The lab starts from a common situation: databases with local accounts only, created inside each database and rarely reviewed, while everything else (people, servers, applications) is already managed in Active Directory.

The objective is to move the database layer to central identity (AD, using LDAP and Kerberos) and central secrets (HashiCorp Vault), following the steps a platform team would use:

1. **Starting state:** the platform and application run, AD exists, and every database login is local.
2. **Cycle 1:** discovery, gap analysis and remediation of the database logins.
3. **Drift:** new local accounts are added on purpose.
4. **Cycle 2:** the same discovery, gap analysis and remediation find and fix them again.

## 2. Environments

| Environment | Purpose | Runs |
|---|---|---|
| Pipeline | Control machine for everything else | Ansible, Docker image builds, deployments, database client tools |
| Dev | Day-to-day development of the application | The application and all four databases on one server |
| UAT | Production-like environment | Domain controller, Vault, application server, monitoring, and a 3-node cluster for each database |
| DR | Disaster recovery | The third node of each UAT cluster, in a second region |

Each environment is a Terraform workspace with its own state, built from the same code. Values come from variable files only.

## 3. Regions and network

| Item | Value |
|---|---|
| Main region | Central India, using 2 availability zones |
| DR region | South India |
| Connection between regions | VNet peering in both directions |
| Outbound internet for private VMs | NAT Gateway in each region |
| Public IP | Pipeline VM only. SSH allowed from one laptop IP, kept as a Terraform variable |
| Access to other VMs | Through the Pipeline VM, over private IPs |

**Subnets in each region** (address ranges are set in `network.tfvars`):

| Subnet | Holds |
|---|---|
| management | Pipeline VM |
| identity | Domain controller, Vault |
| app | Dev server, UAT application server, monitoring |
| data | Database nodes |

Each subnet has its own network security group. Database ports are open only from the app and management subnets, and between database nodes for replication.

**DNS, in two phases:**

1. **Build:** the VNets use Azure DNS, so first-boot scripts can reach package repositories.
2. **Join:** after the domain controller is set up, the VNets' DNS server is set to the domain controller's static IP. The domain controller answers for the lab domain and forwards everything else to Azure DNS.

## 4. Servers

| Server | Environment | Size | Placement | Baseline | Set up by Ansible roles |
|---|---|---|---|---|---|
| Pipeline VM | Pipeline | B2ls_v2 | Central India | `ubuntu-baseline.sh` (control) | `db_clients`, `ad_client` |
| Dev server | Dev | B2s_v2 | Central India | `ubuntu-baseline.sh` (base) | `common`, `ad_client`, all four database roles, application |
| Domain controller | UAT | B2s_v2 | Central India, static private IP | `windows-baseline.ps1` | `ad` |
| Vault | UAT | B2ls_v2 | Central India | `ubuntu-baseline.sh` (base) | Vault role (later stage) |
| Application server | UAT | D2s_v5 | Central India | `ubuntu-baseline.sh` (base) | `ad_client`, application |
| Monitoring | UAT | B2s_v2 | Central India | `ubuntu-baseline.sh` (base) | Prometheus and Grafana (later stage) |
| Database nodes | UAT and DR | D2s_v5 | See section 5 | `ubuntu-baseline.sh` (base) | `common`, `ad_client`, one database role each |

- Every Linux VM runs Ubuntu 22.04 LTS, with a data disk and a log disk, and stops every night.
- The domain controller uses a supported Windows Server image (the 2022 small-disk image used for testing is blocked after February 2027).
- The Pipeline VM's own inventory, `local.yml`, holds only the `control` group.

## 5. Database topology

**Dev:** MongoDB, PostgreSQL, Neo4j and Redis on the one Dev server, each with small memory settings so they fit together.

**UAT:** each database runs as a 3-node cluster:

| Database | Node 1 | Node 2 | Node 3 | How clients connect |
|---|---|---|---|---|
| MongoDB 7.0 Enterprise | Central India, zone 1 | Central India, zone 2 | South India | Driver connects to the replica set and follows the primary |
| PostgreSQL 16 | Primary, zone 1 | Standby, zone 2 | Standby, South India | Internal load balancer in front of the primary |
| Neo4j 5.26 Enterprise | Zone 1 | Zone 2 | South India | Driver routing (`neo4j://`) |
| Redis | Primary, zone 1 | Replica, zone 2 | Replica, South India | Redis Sentinel on each node finds the primary |

- The South India nodes are the DR copy. For MongoDB, the DR member has priority 0, so it never becomes primary on its own.
- PostgreSQL is the only database behind a load balancer. The others use driver-side routing.
- How PostgreSQL fails over (manual promotion or a tool such as Patroni) is decided in the UAT stage.

## 6. The application: community helpdesk

**The problem it solves:** in an apartment community, residents report problems (plumbing, power, lifts, common areas) by phone or chat groups, and requests get lost. The helpdesk gives one place to raise a request, assign it to the right vendor, follow progress and close it.

**Users and roles:**

| Role | Can do |
|---|---|
| Resident | Raise tickets for their flat or common areas, add comments and photos, see their own tickets |
| Facility manager | See all tickets, assign them to vendors, change priority and status |
| Vendor | See tickets assigned to them, update progress, close work |
| Admin | Manage flats, blocks, vendors and settings |

**Main features:** raise a ticket, assign it, comment and attach photos, change status, notifications, and simple reports (open tickets per block, average time to close, tickets per vendor).

**Where the data lives:**

| Database | Holds | Why this database |
|---|---|---|
| PostgreSQL | Blocks, flats, residents, vendors, tickets, assignments, status history | Structured records with relations and reports |
| MongoDB | Ticket comments, photos and documents, activity log | Flexible documents of different shapes |
| Neo4j | Who lives in which flat, which vendor covers which skill and block, escalation paths | Relationships and paths between people and places |
| Redis | Sessions, notification queue, cached counts for dashboards | Short-lived, fast data |

**How it is built and run:**

- Python with **Django**: server-rendered pages, forms and the admin site, no separate front-end project.
- Database drivers: Django's own layer for PostgreSQL, `pymongo` for MongoDB, the `neo4j` driver, and `redis-py`.
- Packaged as a **Docker image**, built on the Pipeline VM and deployed by Ansible: on the Dev server in Dev, and on the application server in UAT.
- Users log in with their **AD account** (LDAPS to the domain controller). AD groups decide the role in the app.
- The app connects to the databases with **local database accounts** in the starting state. Their passwords come from the Ansible vault at deploy time.

## 7. Identity in the starting state

| What | Where it lives at the start |
|---|---|
| Staff, workers and residents | AD, from the master data files (section 8) |
| Groups (who can do what) | AD |
| Linux logins on every server | AD, through SSSD. Local `labadmin` stays as a fallback |
| `sudo` rights | AD group `dipl-linux-admins` |
| Application service accounts | AD |
| Logins to the helpdesk application | AD, over LDAPS |
| **Database logins** | **Local to each database** (section 8.2) |

The lab domain is `dipl.internal` (Kerberos realm `DIPL.INTERNAL`), with an internal certificate authority that issues the domain controller's LDAPS certificate. Every Linux server trusts that CA.

## 8. Master data: who exists at the start

The roles never contain account names. They read them from **master data files** in CSV format, which can be filled in with Excel by someone who does not use Ansible. This is the same rule as for Terraform: no values in the code.

- **Committed:** an example of each file (`staff.csv.example`, `residents.csv.example`, `db_accounts.csv.example`), holding the default data described below.
- **Local, not committed:** the real files for each environment, copied from the examples and edited.
- **No passwords in any CSV file.** Passwords are kept in the Ansible vault for each environment.
- **Checked before anything is created.** The roles stop with a clear message on a missing column, a duplicate account, a group that does not exist, or a name that breaks the naming convention.

### 8.1 Naming convention

| Object | Pattern | Example |
|---|---|---|
| Staff account | `<job prefix>.<first name>` | `dba.anita` |
| Vendor account | `ven.<trade>` | `ven.plumbing` |
| Resident account | `res.<first name>.<flat>` | `res.meera.a101` |
| Service account | `svc-<system>-<purpose>` | `svc-helpdesk-ldap` |
| AD group | `<prefix>-<team or app role>` | `dipl-dbas` |
| Local database account | `<purpose>` or `<first name>_dba` | `helpdesk_app`, `anita_dba` |

Job prefixes: `ops` (operations), `dba` (database team), `dev` (developer), `fm` (facility manager), `hd` (helpdesk admin), `ven` (vendor), `res` (resident).

### 8.2 Groups

Groups are part of the design, not changing data, so they are defined in the AD role's defaults. All AD objects sit under the `Lab` OU.

| Group | Purpose |
|---|---|
| `dipl-linux-admins` | Log in to every Linux server, with `sudo` |
| `dipl-dbas` | Log in to database servers and the Pipeline VM |
| `dipl-developers` | Log in to the Dev server |
| `dipl-helpdesk-residents` | Helpdesk role: Resident |
| `dipl-helpdesk-facility` | Helpdesk role: Facility manager |
| `dipl-helpdesk-vendors` | Helpdesk role: Vendor |
| `dipl-helpdesk-admins` | Helpdesk role: Admin |

### 8.3 `staff.csv`: operations teams, workers and service accounts

**Columns:** `account`, `type` (`person` or `service`), `first_name`, `last_name`, `job`, `groups` (several separated by `;`), `description`

Staff accounts are created in `OU=Users`, service accounts in `OU=ServiceAccounts`. Each account has its own password in the vault.

**Default data:**

| account | type | job | groups |
|---|---|---|---|
| `ops.kiran` | person | Linux administrator | `dipl-linux-admins` |
| `dba.anita` | person | Database administrator | `dipl-dbas` |
| `dba.vikram` | person | Database administrator | `dipl-dbas` |
| `dev.rahul` | person | Developer | `dipl-developers` |
| `fm.sunita` | person | Facility manager | `dipl-helpdesk-facility` |
| `ven.plumbing` | person | Vendor (plumbing) | `dipl-helpdesk-vendors` |
| `ven.electrical` | person | Vendor (electrical) | `dipl-helpdesk-vendors` |
| `hd.admin` | person | Helpdesk admin | `dipl-helpdesk-admins` |
| `svc-helpdesk-ldap` | service | Helpdesk application | (none) |
| `svc-monitoring` | service | Monitoring, later stage | (none) |

The test users `lab.user1` and `lab.user2` from the AD role's first version are replaced by this data.

### 8.4 `residents.csv`: residents

**Columns:** `account`, `first_name`, `last_name`, `block`, `flat`, `phone`, `email`

- Created in their own OU, `OU=Residents`, and added to `dipl-helpdesk-residents`.
- Can hold more than 1,000 rows, so residents are created in **one bulk step** on the domain controller that adds only the accounts that do not exist yet, instead of one task per account.
- **One initial password for all residents**, from the vault.
- Residents get **no server logins and no database accounts**, only an AD account and a helpdesk login.
- The same file is also the **starting data of the helpdesk application**: blocks, flats, and who lives where.

The example file holds a few rows to show the format. A small script, `tools/generate_residents.py`, creates a full test file with made-up names, blocks and flats.

### 8.5 `db_accounts.csv`: local database accounts

**Columns:** `database` (`mongodb`, `postgresql`, `neo4j` or `redis`), `account`, `kind`, `permissions`, `finding`

Each database role creates the accounts whose `database` column matches it. The `finding` column records what cycle 1 discovery should report, so the expected result is written down before discovery runs. Each account has its own password in the vault.

**Default data, MongoDB** (application data in `helpdesk_docs`):

| account | kind | permissions | finding |
|---|---|---|---|
| `dipl_mongo_admin` | Admin | `root` | Local admin, to keep as break-glass only |
| `helpdesk_app` | Application | `readWrite` on `helpdesk_docs` | Application password in a config file |
| `helpdesk_report` | Reporting | `read` on `helpdesk_docs` | Static password |
| `anita_dba` | Personal | `dbAdminAnyDatabase`, `clusterMonitor` | Person with a local login instead of AD |
| `dba_shared` | Shared | `root` | Shared login, no personal accountability |
| `old_etl` | Unused | `readWrite` on `etl_staging` | Not used, should be removed |

**Default data, PostgreSQL** (application data in `helpdesk`):

| account | kind | permissions | finding |
|---|---|---|---|
| `dipl_pg_admin` | Admin | Superuser | Local admin, to keep as break-glass only |
| `helpdesk_app` | Application | Owner of the `helpdesk` schema | Application password in a config file |
| `helpdesk_report` | Reporting | Read-only on the `helpdesk` schema | Static password |
| `anita_dba` | Personal | `CREATEROLE`, `pg_monitor` | Person with a local login instead of AD |
| `dba_shared` | Shared | Superuser | Shared login, no personal accountability |
| `old_etl` | Unused | Read-write on `etl_staging` | Not used, should be removed |

**Default data, Neo4j:**

| account | kind | permissions | finding |
|---|---|---|---|
| `dipl_neo4j_admin` | Admin | `admin` | Local admin, to keep as break-glass only |
| `neo4j` | Built-in | `admin` | Built-in account still enabled |
| `helpdesk_app` | Application | `editor` | Application password in a config file |
| `helpdesk_report` | Reporting | `reader` | Static password |
| `dba_shared` | Shared | `admin` | Shared login, no personal accountability |

**Default data, Redis:**

| account | kind | permissions | finding |
|---|---|---|---|
| `dipl_redis_admin` | Admin | All commands, all keys | Local admin, to keep as break-glass only |
| `helpdesk_app` | Application | Read and write on `helpdesk:*` keys only | Application password in a config file |
| `monitor` | Monitoring | `INFO` and `PING` only | Static password |

The admin accounts already exist from the database roles. The built-in `neo4j` account is not created by the file; it is listed so discovery's expected result is complete.

Redis Open Source has no LDAP or Kerberos login, so its remediation in cycle 1 uses short-lived ACL users created by Vault instead of AD.

## 9. Later stages

| Stage | Summary |
|---|---|
| Cycle 1 | Discovery of every database login, gap analysis against the target, then LDAP and Kerberos logins for MongoDB, PostgreSQL and Neo4j, Vault-issued credentials for the application and Redis, and removal of the findings |
| Drift and cycle 2 | New local accounts added on purpose, then discovery, gap analysis and remediation again |
| Upgrades | MongoDB 7.0 to 8.0, PostgreSQL and Neo4j to newer versions, each checked against the external logins. Neo4j is upgraded after LDAP and before Kerberos |
| Observability | Prometheus and Grafana for every server and database |
| DR and restore drills | Failover to South India, and restores from backup |
| Data masking | Masked copies of resident contact details for non-production use |

## 10. Open items

| Item | To decide by |
|---|---|
| PostgreSQL failover method (manual or Patroni) | UAT stage |
| Whether Kubernetes is used for the application, or Docker only | Before building the application |
| Supported Windows Server image for the domain controller | Before the Terraform `windows-vm` module |
| Subnet address ranges for the DR region | Before UAT Terraform |
