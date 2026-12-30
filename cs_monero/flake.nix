{
  description = "cs_monero's native library, monero_c's wallet2_api_c, built reproducibly with dnix";

  # Pin the C++ driver until it is available in a dnix release.
  inputs.dnix.url = "github:b0rglet/dnix/7cfe8483d79339a9480a6ae14d381f97450baa67";

  outputs = { self, dnix }: dnix.lib.package {
    src = self;
    config = ./dnix.json;
  };
}
