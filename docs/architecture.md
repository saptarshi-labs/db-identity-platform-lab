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

## 6. The application: FixIt, a community helpdesk

**The problem it solves:** in an apartment community (the default data names it Hogwarts, with four blocks), residents report problems (plumbing, power, lifts, common areas) by phone or chat groups, and requests get lost. FixIt gives one place to raise a request, assign it to the right vendor, follow progress and close it.

**Users and roles:**

| Role | Can do |
|---|---|
| Resident | Raise tickets for their flat or common areas, add comments and photos, see their own tickets |
| Facility manager | See all tickets, assign them to vendors, change priority and status |
| Vendor | See tickets assigned to them, update progress, close work |
| Admin | Manage flats, blocks, vendors and settings |

**Main features:** raise a ticket, assign it, comment and attach photos, change status, notifications, and simple reports (open tickets per block, average time to close, tickets per vendor).

**Categories:** each ticket has a category, and each category is handled by a vendor trade. Categories are data that FixIt's admin manages, not a fixed list in the code. A starting set is loaded at onboarding, and the society can add its own later:

| Category | Examples |
|---|---|
| Electrical | Power failure in a flat, common-area lights, wiring |
| Plumbing | Leaks, blocked drains, low water pressure |
| Housekeeping and cleaning | Common areas, staircases, garbage collection |
| Security | Gate entry, visitors, CCTV |
| Maintenance | Lifts, power backup, water pumps, sewage treatment plant |
| Civil and carpentry | Seepage, cracks, doors and windows, painting |
| Pest control | Mosquitoes, termites, rodents |
| Gardening | Landscaping, trees, park areas |
| Amenities | Clubhouse, gym, pool, parking |

In AD, all vendors share one group, `dipl-fixit-vendors`, which gives the Vendor role in FixIt. Which categories a vendor handles is a FixIt setting, so adding a category needs no change in AD or Ansible.

**Where the data lives:**

| Database | Holds | Why this database |
|---|---|---|
| PostgreSQL | Blocks, flats, residents, vendors, tickets, assignments, status history | Structured records with relations and reports |
| MongoDB | Ticket comments, photos and documents, activity log | Flexible documents of different shapes |
| Neo4j | Who lives in which flat, which vendor covers which skill and block, escalation paths | Relationships and paths between people and places |
| Redis | Sessions, notification queue, cached counts for dashboards | Short-lived, fast data |

**Set-up and onboarding.** The application serves one society (single tenant). Its admin screen covers the first set-up:

1. **Create the data model.** The application creates its own databases, tables and collections (Django migrations for PostgreSQL, and the application itself for MongoDB and Neo4j). Ansible does not create any application data structures.
2. **Upload the society's data.** The application admin uploads two CSV files (section 8.3): the society's people and its residents. The application creates their AD accounts and group memberships, and loads blocks, flats and residents into the databases.
3. **Create the society's database accounts and hand over.** The application creates the database roles and accounts the society needs (section 8.4), then the society's own admin takes over.

**How it is built and run:**

- Python with **Django**: server-rendered pages, forms and the admin site, no separate front-end project.
- Database drivers: Django's own layer for PostgreSQL, `pymongo` for MongoDB, the `neo4j` driver, and `redis-py`.
- Packaged as a **Docker image**, built on the Pipeline VM and deployed by Ansible: on the Dev server in Dev, and on the application server in UAT.
- Users log in with their **AD account** (LDAPS to the domain controller). AD groups decide the role in the app.
- The application uses **two local accounts in each database** (section 8.2): a runtime account for everyday work, and a provisioning account used only by the set-up and onboarding screens. The everyday account never holds admin rights.

## 7. Identity in the starting state

| What | Created by | Where it lives |
|---|---|---|
| IT staff (Linux admins, DBAs, developers) and service accounts | Ansible, from IT's own list (section 8.1) | AD |
| Groups (who can do what) | Ansible (section 8.1) | AD |
| Society people: facility managers, vendors, helpdesk admins, residents | The application's upload screen (section 8.3) | AD |
| Linux logins on every server | Ansible, through SSSD. Local `labadmin` stays as a fallback | AD |
| `sudo` rights | Ansible | AD group `dipl-linux-admins` |
| Logins to FixIt | The application | AD, over LDAPS |
| **Database admin and application accounts** | **Ansible (section 8.2)** | **Local to each database** |
| **Society database accounts** | **The application, at onboarding (section 8.4)** | **Local to each database** |

The lab domain is `dipl.internal` (Kerberos realm `DIPL.INTERNAL`), with an internal certificate authority that issues the domain controller's LDAPS certificate. Every Linux server trusts that CA.

## 8. Accounts and master data

Account names are never written in the roles or the application code. They come from CSV files, which can be filled in with Excel, or from settings. Passwords are never in a CSV file: they are kept in the Ansible vault for each environment, or set by the application at onboarding.

The default data describes a single society called **Hogwarts**, with four blocks named after its houses: Gryffindor, Hufflepuff, Ravenclaw and Slytherin.

**Naming convention:**

| Object | Pattern | Example |
|---|---|---|
| Staff account | `<job prefix>.<first name>` | `dba.hermione` |
| Vendor account | `ven.<trade>` | `ven.plumbing` |
| Resident account | `res.<first name>.<flat>` | `res.harry.g101` |
| Service account | `svc-<system>-<purpose>` | `svc-fixit-ldap` |
| AD group | `<prefix>-<team or app role>` | `dipl-dbas` |
| Local database account | `<system>_<purpose>` | `fixit_runtime` |

Job prefixes: `ops` (operations), `dba` (database team), `dev` (developer), `fm` (facility manager), `hd` (helpdesk admin), `ven` (vendor), `res` (resident). Flat numbers start with the first letter of the block: `G101` is in Gryffindor.

### 8.1 Created by Ansible in AD

**Groups,** part of the design, defined in the AD accounts role's defaults. All AD objects sit under the `Lab` OU.

| Group | Purpose |
|---|---|
| `dipl-linux-admins` | Log in to every Linux server, with `sudo` |
| `dipl-dbas` | Log in to database servers and the Pipeline VM |
| `dipl-developers` | Log in to the Dev server |
| `dipl-fixit-residents` | FixIt role: Resident |
| `dipl-fixit-facility` | FixIt role: Facility manager |
| `dipl-fixit-vendors` | FixIt role: Vendor |
| `dipl-fixit-admins` | FixIt role: Admin |

**OUs:** `Groups`, `Users` (IT staff), `ServiceAccounts`, `SocietyStaff` and `Residents`.

**IT staff and service accounts,** from `ansible/data/staff.csv` (the committed example is `staff.csv.example`; the real file stays local).

Columns: `account`, `type` (`person` or `service`), `first_name`, `last_name`, `job`, `groups` (several separated by `;`), `description`

| account | type | name | job | groups |
|---|---|---|---|---|
| `ops.arthur` | person | Arthur Weasley | Linux administrator | `dipl-linux-admins` |
| `dba.hermione` | person | Hermione Granger | Database administrator | `dipl-dbas` |
| `dba.percy` | person | Percy Weasley | Database administrator | `dipl-dbas` |
| `dev.fred` | person | Fred Weasley | Developer | `dipl-developers` |
| `svc-fixit-ldap` | service | | FixIt: reads users and groups at login | |
| `svc-fixit-setup` | service | | FixIt: creates society people at upload | |

`svc-fixit-setup` gets rights to create and change accounts **only** in the `SocietyStaff` and `Residents` OUs, and to manage members of the FixIt groups. It is not a domain admin.

The test users `lab.user1` and `lab.user2` from the AD role's first version are removed.

### 8.2 Created by Ansible in the databases

The admin accounts already exist from the database roles. The two application accounts are added to each database role.

| Account | MongoDB | PostgreSQL | Neo4j | Redis |
|---|---|---|---|---|
| `dipl_<db>_admin` | Admin (`root`) | Superuser | `admin` | All commands |
| `fixit_runtime` | Runtime: read and write on the FixIt databases | Runtime: owns the FixIt data | Runtime: read and write | Read and write on `fixit:*` keys |
| `fixit_setup` | Creates the FixIt databases, roles and users | `CREATEDB`, `CREATEROLE` | Manages users and roles | (none) |

### 8.3 Uploaded through the application

Two CSV files, uploaded by the application admin on the set-up screen. The application checks them before loading anything (missing columns, duplicates, names that break the naming convention), and adds only the accounts that do not exist yet, so the upload works the same for a few rows or thousands.

**`society_staff.csv`:** facility managers, vendors and helpdesk admins, created in `OU=SocietyStaff`.

Columns: `account`, `first_name`, `last_name`, `job`, `groups`, `description`

| account | name | job | groups |
|---|---|---|---|
| `fm.argus` | Argus Filch | Facility manager | `dipl-fixit-facility` |
| `ven.plumbing` | Myrtle Warren | Vendor (plumbing) | `dipl-fixit-vendors` |
| `ven.electrical` | Mundungus Fletcher | Vendor (electrical) | `dipl-fixit-vendors` |
| `hd.minerva` | Minerva McGonagall | Helpdesk admin | `dipl-fixit-admins` |

**`residents.csv`:** provided by the society's management office, created in `OU=Residents` and added to `dipl-fixit-residents`. The same file loads the society's blocks, flats and residents into the databases.

Columns: `account`, `first_name`, `last_name`, `block`, `flat`, `phone`, `email`

The example holds ten residents across the four blocks, for example `res.harry.g101` (Harry Potter, Gryffindor, G101). One flat can have more than one resident. Phone numbers use a dummy range, and emails use the reserved `hogwarts.example` domain.

Example files for both are kept with the application code.

### 8.4 Created by the application at onboarding

At onboarding, the application uses `fixit_setup` to create the society's database roles and accounts, then hands them over to the society:

| Database | Roles | Accounts |
|---|---|---|
| MongoDB | `fixit_rw`, `fixit_read` | `fixit_report` (member of `fixit_read`) |
| PostgreSQL | `fixit_rw`, `fixit_read`, with default privileges for future tables | `fixit_report` (member of `fixit_read`) |
| Neo4j | `fixit_rw`, `fixit_read` | `fixit_report` (member of `fixit_read`) |

Privileges are given to roles, and accounts are members of roles, so access is managed by membership rather than by granting to each account.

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
| FixIt notifications: in-app only, or also email to a local test mailbox | Before building FixIt |
| Where FixIt stores photos: MongoDB (GridFS) or Azure storage | Before building FixIt |
| Residents' first login: forced password change after the shared initial password | Before building FixIt |
| Ticket priority and time limits, with escalation to the facility manager | Before building FixIt |
| Starting categories: built into FixIt, or loaded from a sample file | Before building FixIt |
