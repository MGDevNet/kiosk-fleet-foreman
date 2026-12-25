#!/bin/bash
# Install + enroll the Wazuh agent on a packing station (x86 kiosk), same version as the manager.
#   ssh HOST 'bash -s' < scripts/install-wazuh-agent.sh
# Manager: wazuh CT105 (pve7) 10.0.50.98, enrollment 1515 without password; group PackinStation_Linux.
# The version is pinned (apt-mark hold) so it never runs ahead of the manager.
# The agent watches system files / inventory / CIS / vulnerabilities; it does not touch CUPS, QZ, Chrome or the printer.
set -e
VER=4.14.9-1; MGR=10.0.50.98; GROUP=PackinStation_Linux
if ! dpkg -s wazuh-agent >/dev/null 2>&1; then
  curl -fsSL https://packages.wazuh.com/key/GPG-KEY-WAZUH | sudo -n gpg --dearmor -o /usr/share/keyrings/wazuh.gpg --yes
  sudo -n chmod 644 /usr/share/keyrings/wazuh.gpg
  echo "deb [signed-by=/usr/share/keyrings/wazuh.gpg] https://packages.wazuh.com/4.x/apt/ stable main" | sudo -n tee /etc/apt/sources.list.d/wazuh.list >/dev/null
  sudo -n apt-get update -qq -o Dir::Etc::sourcelist=sources.list.d/wazuh.list -o Dir::Etc::sourceparts=- >/dev/null 2>&1
  sudo -n env WAZUH_MANAGER=$MGR WAZUH_AGENT_GROUP=$GROUP WAZUH_AGENT_NAME="$(hostname)" DEBIAN_FRONTEND=noninteractive \
    apt-get install -y -qq wazuh-agent=$VER >/dev/null 2>&1
fi
sudo -n apt-mark hold wazuh-agent >/dev/null
sudo -n systemctl daemon-reload; sudo -n systemctl enable wazuh-agent >/dev/null 2>&1; sudo -n systemctl restart wazuh-agent
for i in $(seq 1 30); do sudo -n grep -q "Connected to the server" /var/ossec/logs/ossec.log && break; sleep 2; done
echo "$(hostname): wazuh-agent $(dpkg-query -W -f='${Version}' wazuh-agent) $(systemctl is-active wazuh-agent) | $(sudo -n grep -oE 'Connected to the server.*' /var/ossec/logs/ossec.log | tail -1)"
