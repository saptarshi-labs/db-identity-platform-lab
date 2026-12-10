# db-identity-platform-lab

Personal lab project.

The objective is to build a small setup on Azure with MongoDB, PostgreSQL and
Neo4j, along with a sample application that uses them. At the start, the
databases use local users and passwords, as many older setups still do. They
are then moved step by step to AD, LDAP, Kerberos and Vault. After that, the
setup is checked for anything still not covered, the gaps are fixed, and the
whole check is run again.

Current status: Stage 1, laptop setup and the first Azure servers.

Tools used: Azure, Terraform, Ansible, Ubuntu 22.04, MongoDB 7.0, PostgreSQL 16,
Neo4j 5.26, Python.

All data, names and users in this repo are made up and not taken from any
company.