#!/bin/bash

ansible-playbook -i inventories/gcp.ini ansible/dynatrace.yml --vault-password-file /home/june/Magang/ansible/.vault_pass