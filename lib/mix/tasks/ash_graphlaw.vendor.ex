# Copyright 2026 ash_graphlaw contributors <https://github.com/seanchatmangpt/ash_graphlaw/graphs/contributors>
# SPDX-License-Identifier: MIT

defmodule Mix.Tasks.AshGraphlaw.Vendor do
  # UNSUPPORTED(generator-capability): hand-written; no pack emits a wasm vendoring task.
  @shortdoc "Vendors the pinned GraphLaw wasm into priv/graphlaw, verified against MANIFEST.json"

  @moduledoc """
  Vendors the pinned GraphLaw engine (`graphlaw.wasm`).

  The artifact URL and SHA-256 come from `priv/graphlaw/MANIFEST.json`. A candidate file is kept
  only when its SHA-256 equals the manifest pin: it is written to a temporary file next to the
  target, re-read and re-hashed, then renamed over the target. On any mismatch the candidate is
  discarded, an already vendored engine is left untouched (an unadmitted input never destroys an
  admitted capability), and the task exits non-zero. The digest is an identity check, not
  authorization.

  ## Usage

      mix ash_graphlaw.vendor
      mix ash_graphlaw.vendor --from /path/to/graphlaw.wasm
      mix ash_graphlaw.vendor --check

  ## Options

    * `--from PATH` - copy a local file instead of downloading, only if its SHA-256 matches.
    * `--check` - verify the existing vendored file; writes nothing; non-zero exit on drift or
      absence.

  Unknown switches raise `OptionParser.ParseError`. `--check` wins over `--from`.

  ## Exit codes

    * `0` - the engine was vendored, or (`--check`) the vendored file equals the pin.
    * `1` - every failure, raised as `Mix.Error` with a typed code in brackets:
      `[wasm_digest_mismatch]` (candidate or vendored bytes differ from the pin; a candidate is
      never kept and an existing verified engine is never deleted or replaced),
      `[wasm_not_vendored]` (`--check` and no file), `[wasm_unreadable]` (`--from` path or
      download failed, or the manifest cannot be read), `[wasm_invalid]` (manifest schema).

  ## Examples

      # download the pinned release asset and keep it only if the digest matches
      mix ash_graphlaw.vendor

      # offline: admit a local copy (rejected, nothing written, on digest mismatch)
      mix ash_graphlaw.vendor --from ~/Downloads/graphlaw.wasm

      # CI: fail when the vendored file drifted from priv/graphlaw/MANIFEST.json
      mix ash_graphlaw.vendor --check
  """

  use Mix.Task

  alias AshGraphLaw.DigestV2

  @switches [from: :string, check: :boolean]
  @manifest_schema "ash_graphlaw.graphlaw.manifest/v1"
  @max_redirects 5

  @doc """
  Runs the task with raw `argv`. Returns `:ok`; raises `Mix.Error` with a `[code]` prefix on
  refusal (see the module documentation for the exit codes).
  """
  @impl Mix.Task
  @spec run([String.t()]) :: :ok
  def run(argv) do
    {opts, _rest} = OptionParser.parse!(argv, strict: @switches)
    dir = priv_dir()
    manifest = read_manifest!(Path.join(dir, "MANIFEST.json"))
    artifact = manifest["artifact"]
    target = Path.join(dir, artifact["file"])
    pin = String.downcase(artifact["sha256"])
    pin512 = artifact["sha512"]

    cond do
      opts[:check] -> check!(target, pin, pin512)
      opts[:from] -> from_file!(opts[:from], target, pin, pin512)
      true -> download!(artifact["url"], target, pin, pin512)
    end
  end

  @doc false
  @spec sha256_hex(binary()) :: String.t()
  def sha256_hex(bytes), do: :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower)

  defp priv_dir do
    if Mix.Project.config()[:app] == :ash_graphlaw do
      Path.join(File.cwd!(), "priv/graphlaw")
    else
      Application.app_dir(:ash_graphlaw, "priv/graphlaw")
    end
  end

  defp read_manifest!(path) do
    case File.read(path) do
      {:ok, raw} ->
        case Jason.decode(raw) do
          {:ok, %{"schema" => @manifest_schema, "artifact" => %{"file" => f, "sha256" => s, "url" => u} = artifact} = m}
          when is_binary(f) and is_binary(s) and is_binary(u) ->
            validate_optional_sha512!(artifact, path)
            m

          {:error, reason} ->
            Mix.raise("[wasm_unreadable] cannot parse manifest #{path}: #{inspect(reason)}")

          _other ->
            Mix.raise("[wasm_invalid] manifest #{path} does not match schema #{@manifest_schema}")
        end

      {:error, reason} ->
        Mix.raise("[wasm_unreadable] cannot read manifest #{path}: #{inspect(reason)}")
    end
  end

  defp validate_optional_sha512!(artifact, path) do
    case Map.fetch(artifact, "sha512") do
      :error ->
        :ok

      {:ok, s512} ->
        case DigestV2.validate_sha512_prefixed(s512) do
          :ok ->
            :ok

          {:error, {:refusal, 0xE820, _reason}} ->
            Mix.raise("[wasm_invalid] manifest #{path} does not match schema #{@manifest_schema} (invalid sha512)")
        end
    end
  end

  defp verify_optional_sha512!(bytes, pin512, source, partial \\ nil) do
    if is_binary(pin512) do
      case DigestV2.verify_digest(bytes, pin512) do
        :ok ->
          :ok

        {:error, {:refusal, 0xE820, _reason}} ->
          if is_binary(partial), do: File.rm(partial)
          reject!(source, pin512, DigestV2.sha512_prefixed(bytes))
      end
    else
      :ok
    end
  end

  defp check!(target, pin, pin512) do
    case File.read(target) do
      {:ok, bytes} ->
        case sha256_hex(bytes) do
          ^pin ->
            verify_optional_sha512!(bytes, pin512, target)
            Mix.shell().info("graphlaw.wasm OK sha256=#{pin}")
            if is_binary(pin512), do: Mix.shell().info("graphlaw.wasm OK sha512=#{pin512}")

          actual ->
            Mix.raise("[wasm_digest_mismatch] #{target}\n  pinned=#{pin}\n  actual=#{actual}")
        end

      {:error, reason} ->
        Mix.raise("[wasm_not_vendored] #{target}: #{inspect(reason)}; run mix ash_graphlaw.vendor")
    end
  end

  defp from_file!(from, target, pin, pin512) do
    bytes =
      case File.read(from) do
        {:ok, bytes} -> bytes
        {:error, reason} -> Mix.raise("[wasm_unreadable] #{from}: #{inspect(reason)}")
      end

    keep!(bytes, target, pin, pin512, from)
  end

  defp download!(url, target, pin, pin512) do
    {:ok, _} = Application.ensure_all_started(:inets)
    {:ok, _} = Application.ensure_all_started(:ssl)
    Mix.shell().info("downloading #{url}")

    case fetch(url, @max_redirects) do
      {:ok, bytes} -> keep!(bytes, target, pin, pin512, url)
      {:error, reason} -> Mix.raise("[wasm_unreadable] download failed for #{url}: #{inspect(reason)}")
    end
  end

  defp fetch(_url, redirects) when redirects < 0, do: {:error, :too_many_redirects}

  defp fetch(url, redirects) do
    uri = URI.parse(url)

    ssl = [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      depth: 4,
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]

    request = {String.to_charlist(url), [{~c"user-agent", ~c"ash_graphlaw-vendor"}]}
    http_opts = [ssl: ssl, timeout: 60_000, connect_timeout: 15_000, autoredirect: false]

    with %URI{scheme: "https"} <- uri,
         {:ok, {{_, status, _}, headers, body}} <-
           :httpc.request(:get, request, http_opts, body_format: :binary) do
      handle_response(status, headers, body, uri, redirects)
    else
      %URI{} -> {:error, :https_required}
      {:error, _} = error -> error
    end
  end

  defp handle_response(200, _headers, body, _uri, _redirects), do: {:ok, body}

  defp handle_response(status, headers, _body, uri, redirects) when status in [301, 302, 303, 307, 308] do
    case List.keyfind(headers, ~c"location", 0) do
      {_, loc} -> fetch(URI.merge(uri, to_string(loc)) |> to_string(), redirects - 1)
      nil -> {:error, {:redirect_without_location, status}}
    end
  end

  defp handle_response(status, _headers, _body, _uri, _redirects), do: {:error, {:http_status, status}}

  defp keep!(bytes, target, pin, pin512, source) do
    case sha256_hex(bytes) do
      ^pin ->
        verify_optional_sha512!(bytes, pin512, source)
        install!(bytes, target, pin, pin512, source)

      actual ->
        reject!(source, pin, actual)
    end
  end

  # Candidate -> temp file -> re-hash the bytes that reached disk -> atomic rename.
  defp install!(bytes, target, pin, pin512, source) do
    File.mkdir_p!(Path.dirname(target))
    partial = target <> ".partial-" <> String.slice(pin, 0, 16)
    File.write!(partial, bytes)
    disk_bytes = File.read!(partial)

    case sha256_hex(disk_bytes) do
      ^pin ->
        verify_optional_sha512!(disk_bytes, pin512, source, partial)
        File.rename!(partial, target)
        sha512_line = if is_binary(pin512), do: "\n  sha512=#{pin512}", else: ""

        Mix.shell().info(
          "vendored #{target}\n  source=#{source}\n  bytes=#{byte_size(bytes)}\n  sha256=#{pin}#{sha512_line}"
        )

      actual ->
        File.rm(partial)
        reject!(source, pin, actual)
    end
  end

  @spec reject!(String.t(), String.t(), String.t()) :: no_return()
  defp reject!(source, pin, actual) do
    Mix.raise(
      "[wasm_digest_mismatch] #{source} rejected, nothing kept, any vendored engine left untouched\n" <>
        "  pinned=#{pin}\n  actual=#{actual}"
    )
  end
end
