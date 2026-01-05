
terraform {
  required_version = ">= 1.3.0"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0" # use a recent 4.x provider
    }
  }
}

provider "azurerm" {
  features {}
}

# ---------- Core networking ----------
resource "azurerm_resource_group" "rg" {
  name     = "rg-sqlvm-demo"
  location = "East US"
}

resource "azurerm_virtual_network" "vnet" {
  name                = "vnet-sqlvm-demo"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  address_space       = ["10.10.0.0/16"]
}

resource "azurerm_subnet" "subnet" {
  name                 = "snet-sql"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = ["10.10.1.0/24"]
}

resource "azurerm_network_security_group" "nsg" {
  name                = "nsg-sqlvm"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name

  # OPTIONAL: RDP from jump-box or your office (restrict the source!)
  security_rule {
    name                       = "allow-rdp-3389"
    priority                   = 1000
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "3389"
    source_address_prefixes    = ["10.10.0.0/16"] # adjust
    destination_address_prefix = "*"
  }

  # Private SQL within VNet (no public SQL)
  security_rule {
    name                       = "allow-sql-1433-private"
    priority                   = 1001
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "1433"
    source_address_prefixes    = ["10.10.0.0/16"] # your app subnets
    destination_address_prefix = "*"
  }
}

resource "azurerm_network_interface" "nic" {
  name                = "nic-sqlvm-01"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name

  ip_configuration {
    name                          = "ipconfig"
    subnet_id                     = azurerm_subnet.subnet.id
    private_ip_address_allocation = "Dynamic"
  }
}

resource "azurerm_network_interface_security_group_association" "nic_nsg" {
  network_interface_id      = azurerm_network_interface.nic.id
  network_security_group_id = azurerm_network_security_group.nsg.id
}

# ---------- Windows VM with SQL image ----------
# Option A: Directly use a SQL Server marketplace image (recommended)
resource "azurerm_windows_virtual_machine" "sqlvm" {
  name                = "vm-sql-01"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  size                = "Standard_D2s_v3"
  admin_username      = "sqladmin"
  admin_password      = "ChangeMe!Passw0rd123"  # store securely (Key Vault/Env)
  network_interface_ids = [azurerm_network_interface.nic.id]

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Premium_LRS"
  }

  # Microsoft SQL Server 2019 on Windows Server 2019 (example)
  source_image_reference {
    publisher = "MicrosoftSQLServer"
    offer     = "SQL2019-WS2019"
    sku       = "Enterprise"            # or Standard/Developer
    version   = "latest"
  }

  # Optional: Boot diagnostics via storage account (omitted for brevity)
}

# ---------- Register SQL VM with SQL IaaS Agent ----------
# This enables portal integration, license config, connectivity, patching, backups.
resource "azurerm_mssql_virtual_machine" "sqlvm_resource" {
  virtual_machine_id = azurerm_windows_virtual_machine.sqlvm.id

  # Licensing: PAYG | AHUB (Azure Hybrid Benefit) | DR
  sql_license_type   = "PAYG"

  # Connectivity: PRIVATE keeps SQL reachable only inside VNet
  sql_connectivity_type            = "PRIVATE"
  sql_connectivity_port            = 1433
  sql_connectivity_update_username = "sqllogin"
  sql_connectivity_update_password = "ChangeMe!SqlLoginP@ss"

  # Auto patching (SQL maintenance window)
  auto_patching {
    day_of_week                           = "Sunday"
    maintenance_window_starting_hour      = 2    # 2 AM local
    maintenance_window_duration_in_minutes = 60
  }

  # Optional: Auto backups (to storage), Key Vault, storage configuration, etc.
  # auto_backup { ... }    # see docs
  # storage_configuration { ... }  # for data/log/tempdb layout
  # assessment { ... }     # best-practices assessment
}
