defmodule Phi.MixProject do
  use Mix.Project

  def project do
    [
      app: :sig,
      version: "0.3.6",
      description: "The Sigma Programming Language",
      deps: deps(),
      package: package()
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  def deps do
    [
      {:ex_doc, ">= 0.0.0", only: :dev}
    ]
  end

  def package() do
    [
      files: ["lib", "priv", "test", "LICENSE", "README.md"],
      licenses: ["ISC"],
      maintainers: ["Namdak Tonpa"],
      name: :sig,
      links: %{"GitHub" => "https://github.com/synrc/sigma"}
    ]
  end
end
