# SPDX-FileCopyrightText: 2026 Rick Golden
#
# SPDX-License-Identifier: Apache-2.0

defmodule NervesUEvent.UEventTest do
  use ExUnit.Case, async: false

  alias NervesUEvent.UEvent

  @card ["devices", "platform", "gpu", "drm", "card0"]
  @hotplug %{
    "devname" => "dri/card0",
    "devtype" => "drm_minor",
    "hotplug" => "1",
    "major" => "226",
    "minor" => "0",
    "subsystem" => "drm"
  }

  setup do
    _ = start_supervised!({PropertyTable, name: NervesUEvent})
    # Echoes what would be sent to the C port
    port = Port.open({:spawn_executable, System.find_executable("cat")}, [:binary, packet: 2])
    %{state: %{port: port, stats: %{}, forward_drm?: true}}
  end

  defp report(state, report) do
    message = {state.port, {:data, :erlang.term_to_binary(report)}}
    assert {:noreply, ^state} = UEvent.handle_info(message, state)
  end

  defp broadcasted(%{port: port}) do
    assert_receive {^port, {:data, message}}, 1000
    {:broadcast, body} = :erlang.binary_to_term(message)

    body
    |> String.split(<<0>>, trim: true)
    |> Map.new(fn line -> line |> String.split("=", parts: 2) |> List.to_tuple() end)
  end

  test "forwards every display change, even if they're identical", %{state: state} do
    for _ <- 1..3 do
      report(state, {:change, @card, @hotplug})

      assert broadcasted(state) == %{
               "ACTION" => "change",
               "DEVPATH" => "/devices/platform/gpu/drm/card0",
               "DEVNAME" => "dri/card0",
               "DEVTYPE" => "drm_minor",
               "HOTPLUG" => "1",
               "MAJOR" => "226",
               "MINOR" => "0",
               "SUBSYSTEM" => "drm"
             }
    end

    assert NervesUEvent.get(@card) == @hotplug
  end

  test "forwards added and removed graphics devices", %{state: state} do
    report(state, {:add, @card, @hotplug})
    assert %{"ACTION" => "add"} = broadcasted(state)

    report(state, {:remove, @card, @hotplug})
    assert %{"ACTION" => "remove"} = broadcasted(state)
  end

  test "doesn't forward other subsystems", %{state: state} do
    report(state, {:change, ["devices", "battery"], %{"subsystem" => "power_supply"}})
    refute_receive {_port, {:data, _message}}, 100
  end

  test "doesn't forward anything if udevd is in charge", %{state: state} do
    report(%{state | forward_drm?: false}, {:change, @card, @hotplug})
    refute_receive {_port, {:data, _message}}, 100
  end
end
