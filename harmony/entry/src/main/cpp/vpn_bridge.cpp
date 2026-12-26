#include <napi/native_api.h>
#include <cerrno>
#include <signal.h>
#include <cstdlib>
#include <memory>
#include <string>

extern "C" {
char *VelaInspect(char *path, int family);
char *VelaStart(char *path, char *name, char *home, int fd, int policy, char *dns);
char *VelaProbe(char *path, char *query, int family);
char *VelaSwitch(char *path, char *name);
char *VelaSelectGroup(char *path, char *group, char *member);
char *VelaCoreOperation(char *action, char *value);
void VelaClose(char *id);
void VelaStop();
char *VelaStats();
char *VelaLogs(char *home, char *offset);
char *VelaClearLogs(char *home);
}

namespace {
constexpr const char *ErrorJson = R"({"error":"原生 VPN 操作失败"})";

std::string take(char *value)
{
    std::unique_ptr<char, decltype(&std::free)> result(value, &std::free);
    return value ? std::string(value) : ErrorJson;
}

std::string read(napi_env env, napi_value value)
{
    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok) {
        return {};
    }
    std::string result(length + 1, '\0');
    if (napi_get_value_string_utf8(env, value, result.data(), result.size(), &length) != napi_ok) {
        return {};
    }
    result.resize(length);
    return result;
}

napi_value text(napi_env env, const std::string &value)
{
    napi_value result = nullptr;
    napi_create_string_utf8(env, value.c_str(), value.size(), &result);
    return result;
}

napi_value inspect(napi_env env, napi_callback_info info)
{
    size_t count = 2;
    napi_value args[2];
    int32_t family = 0;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok || count != 2 ||
        napi_get_value_int32(env, args[1], &family) != napi_ok) {
        return text(env, ErrorJson);
    }
    auto path = read(env, args[0]);
    return text(env, take(VelaInspect(path.data(), family)));
}

struct Request {
    std::string path;
    std::string node;
    std::string group;
    std::string home;
    std::string dns;
    int32_t fd = -1;
    int32_t policy = 0;
    napi_deferred deferred = nullptr;
    napi_async_work work = nullptr;
    std::string result = ErrorJson;
};

enum class Operation { Start, Probe, Switch, SelectGroup, Inspect, Core };

template<Operation operation>
napi_value run(napi_env env, napi_callback_info info)
{
    napi_value promise = nullptr;
    auto request = std::make_unique<Request>();
    if (napi_create_promise(env, &request->deferred, &promise) != napi_ok) {
        napi_throw_error(env, nullptr, "Cannot create VPN operation promise");
        return nullptr;
    }
    constexpr size_t expected = operation == Operation::Start ? 6 :
        (operation == Operation::Switch || operation == Operation::Inspect || operation == Operation::Core ? 2 : 3);
    size_t count = expected;
    napi_value args[6];
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok || count != expected) {
        napi_resolve_deferred(env, request->deferred, text(env, ErrorJson));
        return promise;
    }
    request->path = read(env, args[0]);
    if constexpr (operation == Operation::SelectGroup) {
        request->group = read(env, args[1]);
        request->node = read(env, args[2]);
    } else if constexpr (operation != Operation::Inspect) {
        request->node = read(env, args[1]);
    }
    if constexpr (operation == Operation::Start) {
        if (napi_get_value_int32(env, args[3], &request->fd) != napi_ok ||
            napi_get_value_int32(env, args[4], &request->policy) != napi_ok) {
            napi_resolve_deferred(env, request->deferred, text(env, ErrorJson));
            return promise;
        }
        request->home = read(env, args[2]);
        request->dns = read(env, args[5]);
    }
    if constexpr (operation == Operation::Probe || operation == Operation::Inspect) {
        constexpr size_t familyIndex = operation == Operation::Inspect ? 1 : 2;
        if (napi_get_value_int32(env, args[familyIndex], &request->policy) != napi_ok) {
            napi_resolve_deferred(env, request->deferred, text(env, ErrorJson));
            return promise;
        }
    }
    auto execute = [](napi_env, void *data) {
        auto &work = *static_cast<Request *>(data);
        if constexpr (operation == Operation::Start) {
            work.result = take(VelaStart(work.path.data(), work.node.data(), work.home.data(),
                work.fd, work.policy, work.dns.data()));
        } else if constexpr (operation == Operation::Probe) {
            work.result = take(VelaProbe(work.path.data(), work.node.data(), work.policy));
        } else if constexpr (operation == Operation::SelectGroup) {
            work.result = take(VelaSelectGroup(work.path.data(), work.group.data(), work.node.data()));
        } else if constexpr (operation == Operation::Inspect) {
            work.result = take(VelaInspect(work.path.data(), work.policy));
        } else if constexpr (operation == Operation::Core) {
            work.result = take(VelaCoreOperation(work.path.data(), work.node.data()));
        } else {
            work.result = take(VelaSwitch(work.path.data(), work.node.data()));
        }
    };
    auto complete = [](napi_env callbackEnv, napi_status status, void *data) {
        std::unique_ptr<Request> work(static_cast<Request *>(data));
        napi_resolve_deferred(callbackEnv, work->deferred, text(callbackEnv, status == napi_ok ? work->result : ErrorJson));
        napi_delete_async_work(callbackEnv, work->work);
    };
    if (napi_create_async_work(env, nullptr, text(env, "VelaLink VPN operation"), execute, complete,
        request.get(), &request->work) == napi_ok && napi_queue_async_work(env, request->work) == napi_ok) {
        request.release();
    } else {
        if (request->work) {
            napi_delete_async_work(env, request->work);
        }
        napi_resolve_deferred(env, request->deferred, text(env, ErrorJson));
    }
    return promise;
}

napi_value closeFlow(napi_env env, napi_callback_info info)
{
    size_t count = 1;
    napi_value args[1];
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) == napi_ok && count == 1) {
        auto id = read(env, args[0]);
        if (!id.empty()) {
            VelaClose(id == "*" ? nullptr : id.data());
        }
    }
    napi_value result = nullptr;
    napi_get_undefined(env, &result);
    return result;
}

napi_value stop(napi_env env, napi_callback_info)
{
    VelaStop();
    napi_value result = nullptr;
    napi_get_undefined(env, &result);
    return result;
}

napi_value stats(napi_env env, napi_callback_info)
{
    return text(env, take(VelaStats()));
}

napi_value logs(napi_env env, napi_callback_info info)
{
    size_t count = 2;
    napi_value args[2];
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok || count != 2) {
        return text(env, ErrorJson);
    }
    auto home = read(env, args[0]);
    auto offset = read(env, args[1]);
    return text(env, take(VelaLogs(home.data(), offset.data())));
}

napi_value clearLogs(napi_env env, napi_callback_info info)
{
    size_t count = 1;
    napi_value args[1];
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok || count != 1) {
        return text(env, ErrorJson);
    }
    auto home = read(env, args[0]);
    return text(env, take(VelaClearLogs(home.data())));
}

napi_value ownerExited(napi_env env, napi_callback_info info)
{
    size_t count = 1;
    napi_value args[1];
    int32_t pid = 0;
    bool exited = false;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) == napi_ok && count == 1 &&
        napi_get_value_int32(env, args[0], &pid) == napi_ok && pid > 0) {
        // Signal zero checks process existence without sending a signal.
        exited = kill(pid, 0) == -1 && errno == ESRCH;
    }
    napi_value result = nullptr;
    napi_get_boolean(env, exited, &result);
    return result;
}

napi_value init(napi_env env, napi_value exports)
{
    napi_property_descriptor methods[] = {
        {"inspect", nullptr, inspect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"inspectAsync", nullptr, run<Operation::Inspect>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"start", nullptr, run<Operation::Start>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"probe", nullptr, run<Operation::Probe>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"switchNode", nullptr, run<Operation::Switch>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"selectGroup", nullptr, run<Operation::SelectGroup>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"coreOperation", nullptr, run<Operation::Core>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"closeFlow", nullptr, closeFlow, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"stop", nullptr, stop, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"stats", nullptr, stats, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"logs", nullptr, logs, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"clearLogs", nullptr, clearLogs, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"ownerExited", nullptr, ownerExited, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(methods) / sizeof(methods[0]), methods);
    return exports;
}

napi_module module = {1, 0, nullptr, init, "vpnbridge", nullptr, {nullptr}};
}
extern "C" __attribute__((constructor)) void registerVelaVpnBridge()
{
    napi_module_register(&module);
}
