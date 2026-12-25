/// Adapter names of the LAN search (09-lan N49).
library;

/// Virtual machine and container adapters the LAN search always leaves out.
const List<String> lanSkipAdapters = ['br-', 'veth', 'vmware', 'virtualbox', 'vethernet', 'hyper-v', 'docker', 'wsl'];

/// Virtual-LAN / VPN adapters (Tailscale, ZeroTier, Hamachi, Radmin, WireGuard, OpenVPN).
const List<String> lanVpnAdapters = ['tailscale', 'zerotier', 'vpn', 'tap-', 'tun', 'hamachi', 'radmin', 'wireguard'];

bool lanAdapterSkipped(String nameAndDescription, {bool includeVpn = false}) {
  final l = nameAndDescription.toLowerCase();
  if (lanSkipAdapters.any(l.contains)) return true;
  if (!includeVpn && lanVpnAdapters.any(l.contains)) return true;
  return false;
}
