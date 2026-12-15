# User guide

Steps to build the lab from this repo, in order. More steps will be added
as the lab grows.

## 1. SSH key

An SSH key is needed to log in to the lab servers. If you already have
one, use it. If not, create one with:

```
ssh-keygen -t ed25519
```

Press Enter to keep the default location.

> Note: the file without `.pub` is your private key. Never share it.

## 2. Get the code

### 2.1 Download the project

```
git clone https://github.com/saptarshi-labs/db-identity-platform-lab.git
```

### 2.2 Go to the project folder

```
cd db-identity-platform-lab
```

> Note: run all the commands below from this folder.

## 3. Log in to Azure

### 3.1 Sign in

```
az login
```

### 3.2 Select your subscription

```
az account set --subscription "<subscription name>"
```

To see your subscription names, run `az account list -o table`.

### 3.3 Set the subscription for Terraform

```
$env:ARM_SUBSCRIPTION_ID = (az account show --query id -o tsv)
```

> Note: run this again every time you open a new PowerShell window.

## 4. Create the storage for Terraform state

Terraform needs a place in Azure to keep track of what it creates. This
is done only once.

### 4.1 Run the script

```
powershell -ExecutionPolicy Bypass -File .\scripts\setup\validate-tfstate.ps1
```

It asks for:
- the Azure region, for example `centralindia`
- a storage account name: lowercase letters and digits only, 3 to 24
  characters, not used by anyone else in Azure

The script also creates the file terraform\stacks\network\backend.hcl with these settings.

### 4.2 If it fails at the container step

Azure can take a minute or two to apply new permissions. Wait two
minutes and run:

```
az storage container create -n tfstate --account-name <your storage account> --auth-mode login -o none
```

### 4.3 Check

```
powershell -ExecutionPolicy Bypass -File .\scripts\setup\validate-tfstate.ps1
```

You should see `tfstate` and `protect-tfstate`.

## Removing the state storage

Only do this at the very end, after the rest of the lab is deleted.

```
powershell -ExecutionPolicy Bypass -File .\scripts\setup\delete-tfstate.ps1
```

Type `Delete` when asked. The script prints `false` at the end when the
storage is gone.

> Note: this cannot be undone.