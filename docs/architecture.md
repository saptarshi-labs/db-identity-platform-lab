# Architecture

This document describes the target layout of the lab: environments, network, servers, databases, the application, and the identities that exist at the start. Terraform and Ansible are built from it, so a change here comes first, then the code.

## 1. Purpose and scope

The lab starts from a common situation: databases with local accounts only, created inside each database and rarely reviewed, while everything else (people, servers, applications) is already managed in Active Directory.

The objective is to move the database layer to central identity (AD, using LDAP and Kerberos) and central secrets (HashiCorp Vault), following the steps a platform team would use.

**Phases.** The work runs in three phases, named after how the databases check logins:

| Phase | Database logins | Everything else |
|---|---|---|
| 1. Local | Local accounts with passwords, inside each database | Linux logins, FixIt logins and service accounts are already in AD. People type their AD password |
| 2. LDAP | MongoDB, PostgreSQL and Neo4j check passwords against AD over LDAPS | Unchanged |
| 3. Kerberos | The databases accept Kerberos tickets | Single sign-on everywhere: a user gets a ticket once, then SSH and the databases need no password |

**Discovery cycles.** The phases are driven by two rounds of discovery and gap analysis:

1. **Cycle 1,** at the end of Phase 1: finds every local database login and compares it with the target. Phases 2 and 3 are the remediation.
2. **Drift,** after Phase 3: new local accounts are added on purpose.
3. **Cycle 2:** the same discovery and gap analysis find them, and they are fixed again.

The repository is tagged at the end of each phase (`phase-1`, `phase-2`, `phase-3`), so each phase can be compared with the one before.

## 2. Environments

| Environment | Purpose | Runs |
|---|---|---|
| Pipeline | Control machine for everything else | Ansible, Docker image builds, deployments, database client tools |
| Identity | Shared by every other environment | Domain controller now, Vault later |
| Dev | Day-to-day development of the application | The application and all four databases on one server |
| UAT | Production-like environment | Application server, monitoring, a 3-node cluster for each database, and a load balancer for PostgreSQL |
| DR | Disaster recovery | The third node of each UAT cluster, in a second region |

The network is one Terraform stack. Each environment above is a workspace of the `environments` stack, with its own state and its own `.tfvars` file, written by `set-lab-config.ps1`. Identity is separate from UAT, so UAT can be removed to save money without removing AD.

**Build order:** network, pipeline, identity, then dev and UAT. The second DNS phase (section 3) follows once the domain controller is set up.

## 3. Regions and network

| Item | Value |
|---|---|
| Main region | Central India, using 2 availability zones |
| DR region | South India |
| Connection between regions | VNet peering in both directions |
| Outbound internet for private VMs | NAT Gateway in each region in use, because new Azure VMs have no default internet access |
| DR region in the network | Optional: `set-lab-config.ps1` asks whether to include it. It is added, with its NAT Gateway and the peering, when the DR nodes are built |
| Public IP | Pipeline VM only. SSH allowed from one laptop IP, kept as a Terraform variable |
| Access to other VMs | Through the Pipeline VM, over private IPs |

**Subnets** (address ranges are set in `network.tfvars`):

| Region | Subnet | Holds |
|---|---|---|
| Central India | `mgmt` | Pipeline VM |
| Central India | `dev` | Dev server |
| Central India | `identity` | Domain controller, Vault |
| Central India | `uat-app` | UAT application server, monitoring |
| Central India | `uat-db` | UAT database nodes |
| South India | `uat-db-dr` | DR database nodes |

Dev and UAT sit in separate subnets, so their firewall rules can differ.

Each subnet has its own network security group. Each one allows only the traffic its servers need, then denies all other traffic from inside the network (priority 4000, source `VirtualNetwork`). The deny rule does not affect the load balancer's health checks, which come from Azure's own address.

| Subnet | Allowed in |
|---|---|
| `mgmt` | SSH from the laptop's IP only |
| `identity` | AD ports (TCP and UDP) from all lab networks; SSH from `mgmt` |
| `dev` | SSH and database ports from `mgmt` |
| `uat-app` | SSH, web (80, 443) and Grafana (3000) from `mgmt` |
| `uat-db`, `uat-db-dr` | SSH from `mgmt`; database ports from `uat-app` and `mgmt`; cluster ports (Neo4j, Sentinel, Patroni 8008, etcd 2379-2380) between database nodes in both regions |

Rules are set in `network.tfvars`, through `inbound_rules`.

**DNS, in two phases:**

1. **Build:** the VNets use Azure DNS, so first-boot scripts can reach package repositories.
2. **Join:** after the domain controller is set up, the VNets' DNS server is set to the domain controller's static IP (`dns_servers` for each region in `network.tfvars`, then the network is built again). The domain controller answers for the lab domain and forwards everything else to Azure DNS. Rebuilding the network rewrites `network.tfvars`, so the DR answer must be the same as at the first build, or the DR region is removed.

## 4. Servers

| Server | Workspace | Size | Subnet, IP | Baseline | Set up by Ansible roles |
|---|---|---|---|---|---|
| Pipeline VM | pipeline | B2ls_v2 | `mgmt`, 10.20.1.10, public IP | `ubuntu-baseline.sh` (control) | `db_clients`, `ad_client`, `ad_join` |
| Domain controller (`dipl-dc`) | identity | B2s_v2 | `identity`, 10.20.3.10 | `windows-baseline.ps1` | `ad` |
| Vault | identity | B2ls_v2 | `identity` | `ubuntu-baseline.sh` (base) | Vault role (later stage) |
| Dev server | dev | B2s_v2 | `dev`, 10.20.2.10 | `ubuntu-baseline.sh` (base) | `common`, `ad_client`, `ad_join`, all four database roles, application |
| Application server | uat | D2s_v5 | `uat-app`, 10.20.4.10 | `ubuntu-baseline.sh` (base) | `ad_client`, `ad_join`, application |
| Monitoring | uat | B2s_v2 | `uat-app`, 10.20.4.20 | `ubuntu-baseline.sh` (base) | Prometheus and Grafana (later stage) |
| Database nodes | uat | D2s_v5 | See section 5 | `ubuntu-baseline.sh` (base) | `common`, `ad_client`, `ad_join`, one database role each |

- Every Linux VM runs Ubuntu 22.04 LTS and stops every night. Database servers and monitoring have a data disk (LUN 0, `/data`) and a log disk (LUN 1, `/logs`), which the `common` role finds by LUN.
- The domain controller runs Windows Server 2025 Datacenter (`2025-datacenter-smalldisk-g2`) with a 64 GB OS disk.
- **First boot:** Linux VMs run `ubuntu-baseline.sh` through cloud-init, with their role (`control` or `base`) set per VM. Windows VMs run `windows-baseline.ps1` through an Azure run command.
- **SSH keys:** every VM accepts the laptop's key and the Pipeline VM's Ansible key. The Pipeline VM creates its Ansible key at first boot, and `lab-deploy.ps1` copies the public key to the laptop, so the workspaces built after it can use it.
- **Windows admin password:** asked by `lab-deploy.ps1` with a hidden prompt, never stored in a file. It becomes the domain's `labadmin` password, so it matches `vault_ad_admin_password`.
- The Pipeline VM's own inventory, `local.yml`, holds only the `control` group.

## 5. Database topology

**Dev:** MongoDB, PostgreSQL, Neo4j and Redis on the one Dev server, each with small memory settings so they fit together.

**UAT:** each database runs as a 3-node cluster:

| Database | Node 1 (zone 1) | Node 2 (zone 2) | Node 3 (South India) | How clients connect |
|---|---|---|---|---|
| MongoDB 7.0 Enterprise | `mongo1`, 10.20.5.11 | `mongo2`, 10.20.5.12 | `mongo3`, 10.21.1.11 | Driver connects to the replica set and follows the primary |
| PostgreSQL 16 | `pg1`, 10.20.5.21 | `pg2`, 10.20.5.22 | `pg3`, 10.21.1.21 | Internal load balancer, 10.20.5.100 |
| Neo4j 5.26 Enterprise | `neo1`, 10.20.5.31 | `neo2`, 10.20.5.32 | `neo3`, 10.21.1.31 | Driver routing (`neo4j://`) |
| Redis | `redis1`, 10.20.5.41 | `redis2`, 10.20.5.42 | `redis3`, 10.21.1.41 | Redis Sentinel on each node finds the primary |

- The South India nodes are the DR copy, and are only built when the DR region is included. For MongoDB, the DR member has priority 0, so it never becomes primary on its own.
- **PostgreSQL failover uses Patroni,** with etcd on the three PostgreSQL nodes to agree on the leader. Patroni's own superuser and replication accounts are local accounts, so discovery cycle 1 lists them too.
- **The load balancer** asks each node's Patroni (`8008`, `/primary`) and sends traffic only to the primary. Its members are `pg1` and `pg2`: an internal load balancer can only reach servers in its own network, so a failover to `pg3` in South India is a separate DR step, with clients pointed at `pg3` directly.
- PostgreSQL is the only database behind a load balancer. The others use driver-side routing.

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
- The application uses **local accounts in each database** (section 8.2): a runtime account for everyday work and, where the database allows it, a set-up account used only by the set-up and onboarding screens. The everyday account never holds admin rights.
- Every Redis key and message channel FixIt uses starts with `fixit:` (sessions, cache and the task queue), because its Redis account is limited to that prefix.

## 7. Identity in the starting state

| What | Created by | Where it lives |
|---|---|---|
| IT staff (Linux admins, DBAs, developers) and service accounts | Ansible, from IT's own list (section 8.1) | AD |
| Groups (who can do what) | Ansible (section 8.1) | AD |
| Society people: facility managers, vendors, helpdesk admins, residents | The application's upload screen (section 8.3) | AD |
| Linux logins on every server | Ansible (`ad_join`), through SSSD. Who may log in depends on the server type (section 8.1) | AD |
| `sudo` rights | Ansible | AD group `dipl-linux-admins` |
| SSH | Ansible. Password SSH only for the AD groups allowed on each server | AD. Local `labadmin` stays as a fallback, key-only |
| Logins to FixIt | The application | AD, over LDAPS |
| **Database admin and application accounts** | **Ansible (section 8.2)** | **Local to each database** |
| **Society database accounts** | **The application, at onboarding (section 8.4)** | **Local to each database** |

The lab domain is `dipl.internal` (Kerberos realm `DIPL.INTERNAL`), with an internal certificate authority that issues the domain controller's LDAPS certificate. Every Linux server trusts that CA.

AD users log in to Linux with their short name (`ops.arthur`), get a home folder at first login, and type their AD password. Behind the scenes SSSD checks that password with the domain controller, the standard way for Linux servers joined to AD. Single sign-on with Kerberos tickets comes in Phase 3.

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
| `dipl-dbas` | Log in to database servers and the Pipeline VM, without `sudo` |
| `dipl-developers` | Log in to the Dev server, without `sudo` |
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

Each database role creates its admin account and FixIt's bootstrap accounts. Every password comes from the Ansible vault, and each database has its own passwords. FixIt's database is called `fixit` in every database.

| Database | `dipl_<db>_admin` | `fixit_setup` | `fixit_runtime` |
|---|---|---|---|
| PostgreSQL | Superuser | `CREATEDB` and `CREATEROLE`, not superuser. In PostgreSQL 16 it can only manage roles it created itself | Login only. Gets `fixit_rw` from `fixit_setup` at onboarding |
| MongoDB | `root` | `dbOwner` on the `fixit` database only | No roles. Gets `fixit_rw` from `fixit_setup` at onboarding |
| Neo4j | `admin` | Role `fixit_owner`: all rights on the `fixit` database only | Role `fixit_rw`: read and write data in `fixit`, no schema changes |
| Redis | All commands | Not created | Keys and channels starting with `fixit:` only. No admin commands and no commands that affect the whole server |

**Why Neo4j and Redis differ.** In both, the right to create users or give out roles applies to the whole server and cannot be limited to FixIt's own roles. An account with that right could give itself admin. So in these two databases the platform does that part:

- **Neo4j:** Ansible creates the `fixit` database and the roles `fixit_owner` and `fixit_rw`, and gives them to the two accounts.
- **Redis:** there is no `fixit_setup`. Ansible creates `fixit_runtime` directly, with its limits.

This difference is itself a finding for the gap analysis.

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

At onboarding, the application uses `fixit_setup` to create the society's database roles and accounts, gives `fixit_rw` to `fixit_runtime`, then hands them over to the society:

| Database | Roles | Accounts |
|---|---|---|
| PostgreSQL | `fixit_rw`, `fixit_read`, with default privileges for future tables | `fixit_report` (member of `fixit_read`) |
| MongoDB | `fixit_rw`, `fixit_read` | `fixit_report` (member of `fixit_read`) |
| Neo4j | None: roles are created by Ansible (section 8.2) | None |
| Redis | None | None |

Privileges are given to roles, and accounts are members of roles, so access is managed by membership rather than by granting to each account.

## 9. Running the lab

Everything on the laptop runs from one menu, `scripts\lab-menu.ps1`. It runs the right script with the right values, so nobody types a script name, a stack or a workspace. Each option is described in `docs/setup-guide.html`.

| Group | Options |
|---|---|
| Setup | 1 set up the workstation, 2 create the state storage, 3 check the state storage |
| Build | 4 network, 5 Pipeline VM, 6 domain controller, 7 Dev server, 8 UAT, 9 DNS to the domain controller |
| Day to day | 10 start VMs, 11 stop VMs, 12 fix my IP, 13 check a build |
| Remove | 14 an environment, 15 the network, 16 check a removal, 17 the state storage |

**Scripts behind the menu:**

| Script | Does |
|---|---|
| `setup-workstation.ps1` | SSH key, laptop IP, name prefix, Azure sign-in and subscription |
| `create-tfstate.ps1`, `validate-tfstate.ps1`, `delete-tfstate.ps1` | The storage account that holds Terraform's state |
| `set-lab-config.ps1` | Asks the settings and writes the `.tfvars` files |
| `lab-deploy.ps1` | Terraform init, plan and apply (or destroy) for one stack or workspace, then the checks |
| `validate-apply.ps1`, `validate-destroy.ps1` | Checks after a build or a removal |
| `lab-vm.ps1` | Starts or stops VMs, and updates the laptop IP in the access rule |
| `lib\lab-log.ps1` | Shared logging, loaded by every script |

**Logs,** kept in `logs\` and never committed:

- `lab-menu-<date>.log`: one line for each choice, start and result. A result line names the fix and the detail log.
- `<date>_<time>_<step>.log`: everything shown on screen during one run, including the questions and answers, Terraform and Azure CLI output, and check results. Passwords appear as `(hidden)`.

**When a step fails,** the script stops with a `Failed at:` line and exit code 1. The menu reads that run's detail log, matches the error against a list of known causes, and shows one fix with the option to choose next. If the same step fails the same way again, it asks for the detail log to be looked at.

## 10. Phases and later stages

| Stage | Summary |
|---|---|
| Phase 1 | Starting state (this document), then discovery cycle 1 and its gap analysis |
| Phase 2 | LDAP logins for MongoDB, PostgreSQL and Neo4j. Redis stays on local accounts, because open-source Redis has no LDAP |
| Phase 3 | Kerberos for the databases that support it, and single sign-on for Linux logins. Then drift and discovery cycle 2 |
| Upgrades | MongoDB 7.0 to 8.0, PostgreSQL and Neo4j to newer versions, each checked against the external logins. Neo4j is upgraded after LDAP and before Kerberos |
| Observability | Prometheus and Grafana for every server and database |
| DR and restore drills | Failover to South India, and restores from backup |
| Data masking | Masked copies of resident contact details for non-production use |

## 11. Open items

| Item | To decide by |
|---|---|
| Whether Kubernetes is used for the application, or Docker only | Before building the application |
| FixIt notifications: in-app only, or also email to a local test mailbox | Before building FixIt |
| Where FixIt stores photos: MongoDB (GridFS) or Azure storage | Before building FixIt |
| Residents' first login: forced password change after the shared initial password | Before building FixIt |
| Ticket priority and time limits, with escalation to the facility manager | Before building FixIt |
| Starting categories: built into FixIt, or loaded from a sample file | Before building FixIt |
| When Vault takes over the passwords of accounts that stay local (Redis, FixIt's own accounts) | Before Phase 2 |
| Neo4j Enterprise licence: the evaluation licence runs for 30 days, so the lab needs another arrangement, or Neo4j Community with no LDAP or Kerberos (recorded as a finding) | Before UAT |
| Ansible tasks that manage Neo4j users and roles use `bolt://localhost`; a Neo4j cluster needs the cluster-aware address (`neo4j://`) | Before UAT |
| AD role script tasks always show as "would change" in a dry run; make them dry-run aware | Before UAT |
| How residents reach FixIt from outside the lab (today only from `mgmt`) | Before UAT |
| Ansible inventories for the real lab, generated from Terraform's outputs | Before the first Ansible run on the real lab |
| Ansible options in the menu: a "Configure" group that runs playbooks on the Pipeline VM over SSH, with the vault password typed at Ansible's own prompt | Before the first Ansible run on the real lab |
