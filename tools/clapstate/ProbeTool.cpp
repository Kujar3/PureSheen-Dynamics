// A CLAP host small enough to read in one sitting, asked one question: which parameter values do not survive a state
// round trip, and in which step do they move? clap-validator reports "the saved state does not come back" without
// saying which step moved the value; this prints every value between the steps, one parameter at a time if wanted.
//
// Independent of the build system on purpose: one file, the CLAP headers, dlopen of a built .clap. No JUCE - it sees
// the plugin exactly as a DAW does, through the CLAP-facing values. Those are JUCE's normalised 0..1 for every float
// parameter (CLAP_USE_JUCE_PARAMETER_RANGES is DISCRETE here), so a range like 20 Hz .. 20 kHz is addressed as 0..1.
//
//   ProbeTool <plugin.clap> [--set <name-part>=<value>] [--set-id <clap id>=<value>] [--random [seed]]
//                           [--skip <name-part>] [--filter <name-part>] [--process] [--blocks n] [--repeat n]
//                           [--list] [--show-all] [--dump-state <file>] [--load <file>]
//
// The steps, with the values that moved printed between each pair of them:
//   set     the host sends param_value events and calls params flush
//   proc    the plugin processes blocks (it may answer with values of its own)
//   save    the state extension saves to memory
//   load    a fresh instance loads those bytes, the way a DAW reloads a plug-in
//   proc2   the fresh instance processes the same blocks
//   resave  the fresh instance saves again; the bytes are compared with the first save
//
//   ProbeTool ".../CLAP/PureSheen Dynamics.clap" --set "Low Cutoff (B)=0.011" --dump-state /tmp/state.xml
//   ProbeTool ".../CLAP/PureSheen Dynamics.clap" --random --process --repeat 3
#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <string>
#include <vector>

#include <clap/clap.h>
#include <clap/ext/params.h>
#include <clap/ext/state.h>
#include <clap/factory/plugin-factory.h>
#include <clap/stream.h>

namespace
{
struct Param
{
    clap_id id = 0;
    std::string name, module;
    double min = 0.0, max = 0.0, def = 0.0;
    bool stepped = false;   // CLAP_PARAM_IS_STEPPED: a host may only send whole numbers (0 or 1 for a toggle)
};

struct ValueSet
{
    std::string label;
    std::vector<double> v;   // one per param, same order as params[]
};

const void* CLAP_ABI hostGetExtension (const clap_host_t*, const char*) { return nullptr; }
void CLAP_ABI hostNoop (const clap_host_t*) {}

struct Instance
{
    const clap_plugin_t* p = nullptr;
    const clap_plugin_params_t* params = nullptr;
    const clap_plugin_state_t* state = nullptr;
};

struct SaveStream
{
    std::string data;
};

int64_t CLAP_ABI saveWrite (const clap_ostream_t* stream, const void* buffer, uint64_t size)
{
    auto* out = static_cast<SaveStream*> (stream->ctx);
    out->data.append (static_cast<const char*> (buffer), size);
    return (int64_t) size;
}

struct LoadStream
{
    const char* data;
    size_t size, pos;
};

int64_t CLAP_ABI loadRead (const clap_istream_t* stream, void* buffer, uint64_t size)
{
    auto* in = static_cast<LoadStream*> (stream->ctx);
    const size_t take = std::min ((size_t) size, in->size - in->pos);
    std::memcpy (buffer, in->data + in->pos, take);
    in->pos += take;
    return (int64_t) take;
}

// host -> plugin parameter events
struct EventList
{
    std::vector<clap_event_param_value_t> events;

    static uint32_t CLAP_ABI size (const clap_input_events_t* list)
    {
        return (uint32_t) ( (EventList*) list->ctx )->events.size();
    }

    static const clap_event_header_t* CLAP_ABI get (const clap_input_events_t* list, uint32_t index)
    {
        return & ( (EventList*) list->ctx )->events[index].header;
    }

    clap_input_events_t wrap()
    {
        clap_input_events_t e;
        e.ctx = this;
        e.size = &EventList::size;
        e.get = &EventList::get;
        return e;
    }
};

struct OutList
{
    size_t pushed = 0;

    static bool CLAP_ABI tryPush (const clap_output_events_t*, const clap_event_header_t*)
    {
        return true;   // the host accepts everything; values are read with get_value anyway
    }

    clap_output_events_t wrap()
    {
        clap_output_events_t e;
        e.ctx = this;
        e.try_push = &OutList::tryPush;
        return e;
    }
};

bool nameContains (const std::string& where, const std::string& what)
{
    if (what.empty())
        return false;
    std::string w = what, h = where;
    for (auto& c : w)
        c = (char) std::tolower (c);
    for (auto& c : h)
        c = (char) std::tolower (c);
    return h.find (w) != std::string::npos;
}

// JUCE's skewed normalisation of a log range (a centre at the geometric mean).
double juceSkewNorm (const Param& p, double v)
{
    const double centre = std::sqrt (p.min * p.max);
    if (! (centre > p.min && centre < p.max) || p.max <= p.min)
        return -1.0;
    const double skew = std::log (0.5) / std::log ((centre - p.min) / (p.max - p.min));
    double n = (v - p.min) / (p.max - p.min);
    n = n < 0.0 ? 0.0 : (n > 1.0 ? 1.0 : n);
    return std::pow (n, skew);
}

std::string plainText (const Instance& inst, const Param& p, double v)
{
    char text[256] {};
    if (inst.params != nullptr && inst.params->value_to_text != nullptr
        && inst.params->value_to_text (inst.p, p.id, v, text, sizeof (text)))
        return text;
    return {};
}
} // namespace

int main (int argc, char** argv)
{
    if (argc < 2)
    {
        std::printf ("usage: %s <plugin.clap> [--set name=value] [--random] [--process] ...\n", argv[0]);
        return 2;
    }

    std::setvbuf (stdout, nullptr, _IONBF, 0);
    const std::string path = argv[1];
    bool listParams = false;
    struct Set { std::string name; long long id; double value; bool byId; };
    std::vector<Set> sets;
    std::vector<std::string> skips, filters;
    bool doRandom = false, doProcess = false, showAll = false;
    unsigned long long seed = 12345;
    int blocks = 4, repeats = 1;
    std::string dumpState, loadFile;

    for (int i = 2; i < argc; ++i)
    {
        const std::string a = argv[i];
        auto needValue = [&] (const char* what) -> std::string {
            if (i + 1 >= argc)
            {
                std::printf ("missing value for %s\n", what);
                std::exit (2);
            }
            return argv[++i];
        };

        if (a == "--set" || a == "--set-id")
        {
            const std::string pair = needValue (a.c_str());
            const auto eq = pair.find ('=');
            if (eq == std::string::npos)
            {
                std::printf ("expected name=value, got %s\n", pair.c_str());
                return 2;
            }
            Set s;
            s.name = pair.substr (0, eq);
            s.value = std::atof (pair.substr (eq + 1).c_str());
            s.byId = (a == "--set-id");
            s.id = s.byId ? (clap_id) std::strtoull (s.name.c_str(), nullptr, 10) : 0;
            sets.push_back (s);
        }
        else if (a == "--skip")
            skips.push_back (needValue (a.c_str()));
        else if (a == "--filter")
            filters.push_back (needValue (a.c_str()));
        else if (a == "--random")
        {
            doRandom = true;
            if (i + 1 < argc && argv[i + 1][0] != '-')
                seed = std::strtoull (argv[++i], nullptr, 10);
        }
        else if (a == "--process")
            doProcess = true;
        else if (a == "--blocks")
            blocks = std::atoi (needValue (a.c_str()).c_str());
        else if (a == "--repeat")
            repeats = std::max (1, std::atoi (needValue (a.c_str()).c_str()));
        else if (a == "--list")
            listParams = true;
        else if (a == "--show-all")
            showAll = true;
        else if (a == "--dump-state")
            dumpState = needValue (a.c_str());
        else if (a == "--load")
            loadFile = needValue (a.c_str());
        else
        {
            std::printf ("unknown option %s\n", a.c_str());
            return 2;
        }
    }

    // ---- load the DSO, take the plugin factory
    void* dso = dlopen (path.c_str(), RTLD_NOW | RTLD_LOCAL);
    if (dso == nullptr)
    {
        std::printf ("dlopen failed: %s\n", dlerror());
        return 1;
    }
    auto* entry = static_cast<const clap_plugin_entry_t*> (dlsym (dso, "clap_entry"));
    if (entry == nullptr || ! entry->init (path.c_str()))
    {
        std::printf ("no clap_entry / entry init failed\n");
        return 1;
    }
    auto* factory = static_cast<const clap_plugin_factory_t*> (entry->get_factory (CLAP_PLUGIN_FACTORY_ID));
    if (factory == nullptr)
    {
        std::printf ("no plugin factory\n");
        return 1;
    }

    clap_host_t host {};
    host.clap_version = CLAP_VERSION;
    host.host_data = nullptr;
    host.name = "clap_state_probe";
    host.vendor = "PureSheen";
    host.url = "";
    host.version = "1.0";
    host.get_extension = &hostGetExtension;
    host.request_restart = &hostNoop;
    host.request_process = &hostNoop;
    host.request_callback = &hostNoop;

    const auto* firstDesc = factory->get_plugin_descriptor != nullptr ? factory->get_plugin_descriptor (factory, 0) : nullptr;
    if (firstDesc == nullptr)
    {
        std::printf ("factory has no plugin descriptor\n");
        return 1;
    }
    std::printf ("descriptor: %s / %s\n", firstDesc->id, firstDesc->name);

    auto open = [&] (Instance& inst) -> bool {
        inst.p = factory->create_plugin (factory, &host, firstDesc->id);
        if (inst.p == nullptr || ! inst.p->init (inst.p))
            return false;
        inst.params = (const clap_plugin_params_t*) inst.p->get_extension (inst.p, CLAP_EXT_PARAMS);
        inst.state = (const clap_plugin_state_t*) inst.p->get_extension (inst.p, CLAP_EXT_STATE);
        if (inst.params == nullptr || inst.state == nullptr)
        {
            std::printf ("plugin has no params or no state extension\n");
            return false;
        }
        if (doProcess)
        {
            if (! inst.p->activate (inst.p, 48000.0, 64, 1024))
            {
                std::printf ("activate failed\n");
                return false;
            }
            if (! inst.p->start_processing (inst.p))
            {
                std::printf ("start_processing failed\n");
                return false;
            }
        }
        return true;
    };

    // A plugin destroyed while it is still active makes the wrapper complain, and the complaint reads like a bug in
    // the plugin. The host here closes the instance the way a DAW does: stop, deactivate, destroy.
    auto close = [&] (Instance& inst) {
        if (inst.p == nullptr)
            return;
        if (doProcess)
        {
            inst.p->stop_processing (inst.p);
            inst.p->deactivate (inst.p);
        }
        inst.p->destroy (inst.p);
        inst.p = nullptr;
    };

    Instance a;
    if (! open (a))
        return 1;

    const uint32_t count = a.params->count (a.p);
    std::vector<Param> params (count);
    for (uint32_t i = 0; i < count; ++i)
    {
        clap_param_info_t info {};
        if (! a.params->get_info (a.p, i, &info))
        {
            std::printf ("get_info failed for index %u\n", i);
            return 1;
        }
        params[i].id = info.id;
        params[i].name = info.name;
        params[i].module = info.module;
        params[i].min = info.min_value;
        params[i].max = info.max_value;
        params[i].def = info.default_value;
        params[i].stepped = (info.flags & CLAP_PARAM_IS_STEPPED) != 0;
    }
    // Not params[0].module: the first parameter of these plugins sits in no module at all, which read as a
    // blank plugin name. The descriptor line above already names the plugin.
    std::printf ("parameters: %u\n", count);
    if (listParams)
    {
        for (uint32_t i = 0; i < count; ++i)
        {
            clap_param_info_t info {};
            a.params->get_info (a.p, i, &info);
            const std::string text = plainText (a, params[i], params[i].def);
            std::printf ("idx %3u id %10u flags %08x %-8s min %-10g max %-10g def %-10g  %-34s [%s]  def text %s\n", i, params[i].id,
                         info.flags, (info.flags & CLAP_PARAM_IS_STEPPED) ? "stepped" : "",
                         params[i].min, params[i].max, params[i].def, params[i].name.c_str(),
                         params[i].module.c_str(), text.c_str());
        }
        close (a);
        entry->deinit();
        return 0;
    }

    // ---- decide which values to set
    std::vector<double> wanted (count);
    std::vector<char> wantedSet (count, 0);
    for (uint32_t i = 0; i < count; ++i)
    {
        const auto skip = std::any_of (skips.begin(), skips.end(),
                                      [&] (const std::string& s) { return nameContains (params[i].name, s); });
        if (skip)
            continue;
        for (const auto& s : sets)
        {
            const bool hit = s.byId ? (params[i].id == s.id) : nameContains (params[i].name, s.name);
            if (hit)
            {
                wanted[i] = s.value;
                wantedSet[i] = 1;
            }
        }
        if (doRandom && ! wantedSet[i])
        {
            seed = seed * 6364136223846793005ULL + 1442695040888963407ULL;
            const double r = (double) ( (seed >> 11) & 0xffffffffffffull ) / (double) 0x10000000000000ull;
            wanted[i] = params[i].min + r * (params[i].max - params[i].min);
            // A stepped parameter (a toggle, a mode) only ever receives whole numbers from a host. Sending 0.03 to a
            // toggle makes the plugin hold a value no host can ask for, and the load path then rounds it; that is the
            // probe inventing a difference, so the random values keep to the steps.
            if (params[i].stepped)
                wanted[i] = std::round (wanted[i]);
            wantedSet[i] = 1;
        }
    }

    auto readValues = [&] (const Instance& inst, const std::string& label, ValueSet& out) {
        out.label = label;
        out.v.resize (count);
        for (uint32_t i = 0; i < count; ++i)
        {
            double v = 0.0;
            if (! inst.params->get_value (inst.p, params[i].id, &v))
                v = 0.0 / 0.0;
            out.v[i] = v;
        }
    };

    auto report = [&] (const ValueSet& before, const ValueSet& after) {
        int moved = 0, rounding = 0;
        for (uint32_t i = 0; i < count; ++i)
        {
            if (! filters.empty() && ! std::any_of (filters.begin(), filters.end(),
                                                    [&] (const std::string& f) { return nameContains (params[i].name, f); }))
                continue;
            const double d = after.v[i] - before.v[i];
            if (std::abs (d) < 1.0e-12 || ! std::isfinite (d))
                continue;
            const Param& p = params[i];
            // A state carries the plain value a parameter shows, and norm -> plain -> norm is not exactly reversible on
            // a curved range: a few ulps of the 0..1 value come back on every save/load, far below what a host can see
            // (the text is identical) and within what clap-validator allows. Counted apart, so a real move - a value
            // the state skipped, or a different one - still stands out; that one was 0.04 here, thousands of ulps.
            const double mag = std::abs (before.v[i]);
            const double step = (double) (std::nextafterf ((float) mag, 1.0e30f) - (float) mag);
            const double ulps = step > 0.0 ? std::abs (d) / step : 0.0;
            if (ulps <= 8.0)
            {
                ++rounding;
                std::printf ("  curve %-32s id %10u  %g -> %g  (%+.8g, %.0f ulp)  text %s -> %s\n",
                             p.name.c_str(), p.id, before.v[i], after.v[i], d, ulps,
                             plainText (a, p, before.v[i]).c_str(), plainText (a, p, after.v[i]).c_str());
                continue;
            }
            ++moved;
            const std::string textBefore = plainText (a, p, before.v[i]);
            const std::string textAfter = plainText (a, p, after.v[i]);
            std::printf ("  MOVED %-32s id %10u  %g -> %g  (delta %+.8g, lin %+.8g, skewNorm %.4f -> %.4f, %.0f ulps)"
                         "  text %s -> %s\n",
                         p.name.c_str(), p.id, before.v[i], after.v[i], d,
                         (after.v[i] - before.v[i]) / (p.max - p.min),
                         juceSkewNorm (p, before.v[i]), juceSkewNorm (p, after.v[i]), ulps,
                         textBefore.c_str(), textAfter.c_str());
        }
        std::printf ("%s -> %s: %d parameter value(s) moved%s\n", before.label.c_str(), after.label.c_str(), moved,
                     rounding > 0 ? (", " + std::to_string (rounding) + " only by curve round trip").c_str() : "");
        return moved;
    };

    // ---- set
    {
        EventList ev;
        ev.events.reserve (count);
        for (uint32_t i = 0; i < count; ++i)
            if (wantedSet[i])
            {
                clap_event_param_value_t e {};
                e.header.size = (uint32_t) sizeof (e);
                e.header.time = 0;
                e.header.space_id = CLAP_CORE_EVENT_SPACE_ID;
                e.header.type = CLAP_EVENT_PARAM_VALUE;
                e.header.flags = 0;
                e.param_id = params[i].id;
                e.cookie = nullptr;
                e.note_id = -1;
                e.port_index = -1;
                e.channel = -1;
                e.key = -1;
                e.value = wanted[i];
                ev.events.push_back (e);
            }
        OutList out;
        clap_input_events_t in = ev.wrap();
        clap_output_events_t outw = out.wrap();
        a.params->flush (a.p, &in, &outw);
        std::printf ("set %zu parameter(s) through params flush\n", ev.events.size());
    }

    ValueSet afterSet, afterProc, savedFrom;
    readValues (a, "set", afterSet);

    if (showAll)
        for (uint32_t i = 0; i < count; ++i)
            std::printf ("  %-32s id %10u  %g\n", params[i].name.c_str(), params[i].id, afterSet.v[i]);

    // ---- process on the first instance
    std::vector<float> bufIn (1024 * 2, 0.0f), bufOut (1024 * 2, 0.0f);
    auto processBlocks = [&] (const Instance& inst, int howMany) {
        float* inCh[2] { bufIn.data(), bufIn.data() + 1024 };
        float* outCh[2] { bufOut.data(), bufOut.data() + 1024 };
        clap_audio_buffer_t inBuf { inCh, nullptr, 2, 0, 0 };
        clap_audio_buffer_t outBuf { outCh, nullptr, 2, 0, 0 };
        EventList ev;
        OutList out;
        clap_input_events_t in = ev.wrap();
        clap_output_events_t outw = out.wrap();
        for (int b = 0; b < howMany; ++b)
        {
            clap_process_t proc {};
            proc.steady_time = (int64_t) b * 1024;
            proc.frames_count = 1024;
            proc.transport = nullptr;
            proc.audio_inputs = &inBuf;
            proc.audio_outputs = &outBuf;
            proc.audio_inputs_count = 1;
            proc.audio_outputs_count = 1;
            proc.in_events = &in;
            proc.out_events = &outw;
            if (inst.p->process (inst.p, &proc) == CLAP_PROCESS_ERROR)
            {
                std::printf ("process failed in block %d\n", b);
                return false;
            }
        }
        return true;
    };

    if (doProcess)
    {
        if (! processBlocks (a, blocks))
            return 1;
        readValues (a, "proc", afterProc);
        report (afterSet, afterProc);   // did the plugin push its own values back?
    }
    else
    {
        afterProc = afterSet;
        afterProc.label = "set(no-proc)";
    }

    // ---- save from the first instance
    SaveStream saved;
    clap_ostream_t os { &saved, &saveWrite };
    if (! a.state->save (a.p, &os))
        std::printf ("WARNING: state save returned false\n");
    std::printf ("saved state: %zu bytes\n", saved.data.size());
    if (! dumpState.empty())
    {
        if (FILE* f = std::fopen (dumpState.c_str(), "wb"))
        {
            std::fwrite (saved.data.data(), 1, saved.data.size(), f);
            std::fclose (f);
        }
        else
            std::printf ("cannot write %s\n", dumpState.c_str());
        std::printf ("state written to %s\n", dumpState.c_str());
    }

    // ---- load into fresh instances, compare
    std::string bytes = saved.data;
    if (! loadFile.empty())
    {
        FILE* f = std::fopen (loadFile.c_str(), "rb");
        if (f == nullptr)
        {
            std::printf ("cannot open %s\n", loadFile.c_str());
            return 1;
        }
        std::fseek (f, 0, SEEK_END);
        bytes.assign ((size_t) std::ftell (f), 0);
        std::rewind (f);
        if (std::fread (bytes.data(), 1, bytes.size(), f) != bytes.size())
            std::printf ("short read on %s\n", loadFile.c_str());
        std::fclose (f);
        std::printf ("loading %zu bytes from %s instead\n", bytes.size(), loadFile.c_str());
    }

    ValueSet previous = afterProc;
    for (int cycle = 0; cycle < repeats; ++cycle)
    {
        Instance b;
        if (! open (b))
            return 1;

        LoadStream ls { bytes.data(), bytes.size(), 0 };
        clap_istream_t is { &ls, &loadRead };
        if (! b.state->load (b.p, &is))
            std::printf ("WARNING: state load returned false\n");

        ValueSet afterLoad;
        readValues (b, "load#" + std::to_string (cycle), afterLoad);
        report (previous, afterLoad);

        if (doProcess)
        {
            if (! processBlocks (b, blocks))
                return 1;
            ValueSet afterProc2;
            readValues (b, "proc2#" + std::to_string (cycle), afterProc2);
            report (afterLoad, afterProc2);
            previous = afterProc2;
        }
        else
        {
            previous = afterLoad;
        }

        SaveStream again;
        clap_ostream_t os2 { &again, &saveWrite };
        b.state->save (b.p, &os2);
        if (again.data == bytes)
            std::printf ("resave: %zu bytes, identical\n", again.data.size());
        else
        {
            size_t at = 0;
            while (at < again.data.size() && at < bytes.size() && again.data[at] == bytes[at])
                ++at;
            std::printf ("resave: %zu vs %zu bytes, first difference at %zu\n", again.data.size(), bytes.size(), at);
            for (size_t n = (at > 60 ? at - 60 : 0); n < std::min (at + 120, std::min (again.data.size(), bytes.size())); ++n)
                if (again.data[n] != bytes[n])
                    std::printf ("    byte %zu: saved %d, resaved %d\n", n, (int) (unsigned char) bytes[n],
                                 (int) (unsigned char) again.data[n]);
        }
        bytes = again.data;

        // does the second instance report the same parameter ranges / defaults?
        for (uint32_t i = 0; i < count; ++i)
        {
            clap_param_info_t info {};
            if (b.params->get_info (b.p, i, &info)
                && (info.min_value != params[i].min || info.max_value != params[i].max || info.id != params[i].id))
                std::printf ("  INFO CHANGED index %u id %u -> %u  min %g -> %g  max %g -> %g\n", i, params[i].id,
                             info.id, params[i].min, info.min_value, params[i].max, info.max_value);
        }

        close (b);
    }

    close (a);
    entry->deinit();
    return 0;
}
