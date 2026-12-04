// Framewell Laptop: native power, display and graphics reads shared by the
// dashboard host and the battery agent. C# 5 / .NET Framework 4.8 compatible.
// Original interop implementation; see SystemToolsReferences.txt for API contracts.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace Framewell.Battery {
    public sealed class PowerReading {
        public bool HasBattery;
        public bool OnBattery;
        public int ChargePercent;       // -1 when unknown
        public int SecondsRemaining;    // -1 when unknown or charging
        public bool EnergySaverOn;
    }

    public sealed class HdrDisplay {
        public uint AdapterLow;
        public int AdapterHigh;
        public uint TargetId;
        public bool Internal;
        public bool Supported;
        public bool Enabled;
        public bool ForceDisabled;
    }

    public sealed class GraphicsAdapter {
        public string Name;
        public uint VendorId;
        public uint DeviceId;
        public uint LuidLow;
        public int LuidHigh;
        public ulong DedicatedMemory;
        public bool Software;
        public string LuidKey { get { return "luid_0x" + LuidHigh.ToString("X8") + "_0x" + LuidLow.ToString("X8"); } }
        public bool Nvidia { get { return VendorId == 0x10DE; } }
    }

    public static class Native {
        [StructLayout(LayoutKind.Sequential)]
        struct SystemPowerStatus {
            public byte ACLineStatus, BatteryFlag, BatteryLifePercent, SystemStatusFlag;
            public int BatteryLifeTime, BatteryFullLifeTime;
        }
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetSystemPowerStatus(out SystemPowerStatus status);

        public static PowerReading ReadPower() {
            SystemPowerStatus status;
            if (!GetSystemPowerStatus(out status)) throw new Win32Exception(Marshal.GetLastWin32Error());
            var reading = new PowerReading();
            // BatteryFlag 128 = no system battery, 255 = unknown.
            reading.HasBattery = status.BatteryFlag != 128 && status.BatteryFlag != 255;
            reading.OnBattery = reading.HasBattery && status.ACLineStatus == 0;
            reading.ChargePercent = status.BatteryLifePercent == 255 ? -1 : status.BatteryLifePercent;
            reading.SecondsRemaining = reading.OnBattery ? status.BatteryLifeTime : -1;
            reading.EnergySaverOn = status.SystemStatusFlag == 1;
            return reading;
        }

        // ---- HDR (advanced color) through the documented DisplayConfig API ----
        const uint QdcOnlyActivePaths = 2;
        const int PathSize = 72, ModeSize = 64;
        const uint GetAdvancedColorInfo = 9, SetAdvancedColorState = 10;
        [DllImport("user32.dll")] static extern int GetDisplayConfigBufferSizes(uint flags, out uint paths, out uint modes);
        [DllImport("user32.dll")] static extern int QueryDisplayConfig(uint flags, ref uint paths, IntPtr pathArray, ref uint modes, IntPtr modeArray, IntPtr topology);
        [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(IntPtr packet);
        [DllImport("user32.dll")] static extern int DisplayConfigSetDeviceInfo(IntPtr packet);

        static bool IsInternal(uint technology) {
            // LVDS, embedded DisplayPort, embedded UDI and the internal flag.
            return technology == 6 || technology == 11 || technology == 13 || technology == 0x80000000;
        }

        public static HdrDisplay[] ReadHdr() {
            var result = new List<HdrDisplay>();
            for (int attempt = 0; attempt < 3; attempt++) {
                uint pathCount, modeCount;
                int error = GetDisplayConfigBufferSizes(QdcOnlyActivePaths, out pathCount, out modeCount);
                if (error != 0) throw new Win32Exception(error);
                IntPtr paths = Marshal.AllocHGlobal((int)Math.Max(1, pathCount) * PathSize);
                IntPtr modes = Marshal.AllocHGlobal((int)Math.Max(1, modeCount) * ModeSize);
                try {
                    error = QueryDisplayConfig(QdcOnlyActivePaths, ref pathCount, paths, ref modeCount, modes, IntPtr.Zero);
                    if (error == 122) continue; // topology changed between calls
                    if (error != 0) throw new Win32Exception(error);
                    var seen = new HashSet<string>();
                    for (int i = 0; i < pathCount; i++) {
                        IntPtr path = paths + i * PathSize;
                        uint low = (uint)Marshal.ReadInt32(path, 20);
                        int high = Marshal.ReadInt32(path, 24);
                        uint target = (uint)Marshal.ReadInt32(path, 28);
                        uint technology = (uint)Marshal.ReadInt32(path, 36);
                        if (!seen.Add(low + ":" + high + ":" + target)) continue;
                        var display = new HdrDisplay { AdapterLow = low, AdapterHigh = high, TargetId = target, Internal = IsInternal(technology) };
                        uint value;
                        if (TryGetColor(low, high, target, out value)) {
                            display.Supported = (value & 1) != 0;
                            display.Enabled = (value & 2) != 0;
                            display.ForceDisabled = (value & 8) != 0;
                        }
                        result.Add(display);
                    }
                    return result.ToArray();
                } finally {
                    Marshal.FreeHGlobal(paths);
                    Marshal.FreeHGlobal(modes);
                }
            }
            throw new InvalidOperationException("The display layout kept changing. Try again.");
        }

        static bool TryGetColor(uint low, int high, uint target, out uint value) {
            value = 0;
            IntPtr packet = Marshal.AllocHGlobal(32);
            try {
                for (int i = 0; i < 32; i += 4) Marshal.WriteInt32(packet, i, 0);
                Marshal.WriteInt32(packet, 0, (int)GetAdvancedColorInfo);
                Marshal.WriteInt32(packet, 4, 32);
                Marshal.WriteInt32(packet, 8, (int)low);
                Marshal.WriteInt32(packet, 12, high);
                Marshal.WriteInt32(packet, 16, (int)target);
                if (DisplayConfigGetDeviceInfo(packet) != 0) return false;
                value = (uint)Marshal.ReadInt32(packet, 20);
                return true;
            } finally { Marshal.FreeHGlobal(packet); }
        }

        public static void SetHdr(HdrDisplay display, bool enabled) {
            if (display == null) throw new ArgumentNullException("display");
            IntPtr packet = Marshal.AllocHGlobal(24);
            try {
                Marshal.WriteInt32(packet, 0, (int)SetAdvancedColorState);
                Marshal.WriteInt32(packet, 4, 24);
                Marshal.WriteInt32(packet, 8, (int)display.AdapterLow);
                Marshal.WriteInt32(packet, 12, display.AdapterHigh);
                Marshal.WriteInt32(packet, 16, (int)display.TargetId);
                Marshal.WriteInt32(packet, 20, enabled ? 1 : 0);
                int error = DisplayConfigSetDeviceInfo(packet);
                if (error != 0) throw new Win32Exception(error);
            } finally { Marshal.FreeHGlobal(packet); }
        }

        public static HdrDisplay InternalHdr() {
            foreach (var display in ReadHdr()) if (display.Internal) return display;
            return null;
        }

        // ---- Graphics adapters through DXGI, for naming GPU usage counters ----
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct AdapterDescription {
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description;
            public uint VendorId, DeviceId, SubSysId, Revision;
            public UIntPtr DedicatedVideoMemory, DedicatedSystemMemory, SharedSystemMemory;
            public uint LuidLow;
            public int LuidHigh;
            public uint Flags;
        }
        [ComImport, Guid("29038f61-3839-4626-91fd-086879011a05"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IDXGIAdapter1 {
            void SetPrivateData(); void SetPrivateDataInterface(); void GetPrivateData(); void GetParent();
            void EnumOutputs(); void GetDesc(); void CheckInterfaceSupport();
            [PreserveSig] int GetDesc1(out AdapterDescription description);
        }
        [ComImport, Guid("770aae78-f26f-4dba-a829-253c83d1b387"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IDXGIFactory1 {
            void SetPrivateData(); void SetPrivateDataInterface(); void GetPrivateData(); void GetParent();
            void EnumAdapters(); void MakeWindowAssociation(); void GetWindowAssociation(); void CreateSwapChain(); void CreateSoftwareAdapter();
            [PreserveSig] int EnumAdapters1(uint index, out IDXGIAdapter1 adapter);
            [PreserveSig] bool IsCurrent();
        }
        [DllImport("dxgi.dll")] static extern int CreateDXGIFactory1(ref Guid id, [MarshalAs(UnmanagedType.Interface)] out IDXGIFactory1 factory);

        public static GraphicsAdapter[] ReadAdapters() {
            var result = new List<GraphicsAdapter>();
            Guid id = typeof(IDXGIFactory1).GUID;
            IDXGIFactory1 factory;
            int error = CreateDXGIFactory1(ref id, out factory);
            if (error != 0) throw new Win32Exception(error);
            try {
                for (uint index = 0; index < 16; index++) {
                    IDXGIAdapter1 adapter;
                    if (factory.EnumAdapters1(index, out adapter) != 0) break; // DXGI_ERROR_NOT_FOUND
                    try {
                        AdapterDescription description;
                        if (adapter.GetDesc1(out description) != 0) continue;
                        result.Add(new GraphicsAdapter {
                            Name = description.Description, VendorId = description.VendorId, DeviceId = description.DeviceId,
                            LuidLow = description.LuidLow, LuidHigh = description.LuidHigh,
                            DedicatedMemory = description.DedicatedVideoMemory.ToUInt64(), Software = (description.Flags & 2) != 0
                        });
                    } finally { Marshal.ReleaseComObject(adapter); }
                }
            } finally { Marshal.ReleaseComObject(factory); }
            return result.ToArray();
        }
    }
}
