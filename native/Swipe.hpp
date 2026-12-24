#pragma once

#include <cmath>
#include <cstdint>
#include <format>
#include <optional>
#include <string>

// What to do with a trackpad swipe. No Hyprland types in here, so it can be
// tested without a compositor.
//
// Two routes lead to the overview:
//   closed  Hyprland's own gesture matcher picks out the opening swipe and calls
//           started/moved/finished. Every other swipe is left alone.
//   open    begin/update/end see raw swipes first and claim those with our
//           finger count, so a downward swipe closes the overview instead of
//           running whatever it is bound to on the desktop.
//
// Messages are "begin", "update,<px up>,<ms>" and "end,<cancelled>,<ms>".
class CSwipe {
  public:
    // The shell renews this while the overview is up. If the shell dies, the
    // lease runs out and swipes go back to normal.
    static constexpr uint64_t LEASE_MS = 5000;
    static constexpr double   LOCK_PX  = 6.0;

    struct SResult {
        bool                       claim = false;
        std::optional<std::string> message;
    };

    void setFingers(uint32_t n) {
        m_fingers = n;
    }

    void setOpen(bool open, uint64_t now) {
        m_leaseUntil = open ? now + LEASE_MS : 0;
    }

    bool isOpen(uint64_t now) const {
        return now < m_leaseUntil;
    }

    // raw events
    SResult begin(uint32_t fingers, uint64_t now) {
        m_claimed = m_fingers != 0 && fingers == m_fingers && isOpen(now);
        m_axis    = AXIS_NONE;
        m_x = m_y = 0;
        return {.claim = m_claimed};
    }

    SResult update(double dx, double dy, uint32_t timeMs) {
        if (!m_claimed) {
            m_y += dy;
            return {};
        }
        if (m_axis == AXIS_VERTICAL) {
            const double up = dy + m_y; // with what it took to tell the direction
            m_y             = 0;
            return {.claim = true, .message = moved(up, timeMs)};
        }
        if (m_axis == AXIS_HORIZONTAL)
            return {.claim = true};

        m_x += dx;
        m_y += dy;
        if (std::hypot(m_x, m_y) < LOCK_PX)
            return {.claim = true};

        m_axis = std::abs(m_y) >= std::abs(m_x) ? AXIS_VERTICAL : AXIS_HORIZONTAL;
        if (m_axis == AXIS_HORIZONTAL)
            return {.claim = true};
        return {.claim = true, .message = "begin"};
    }

    SResult end(bool cancelled, uint32_t timeMs) {
        if (!m_claimed)
            return {};
        m_claimed = false;
        if (m_axis != AXIS_VERTICAL)
            return {.claim = true};
        return {.claim = true, .message = finished(cancelled, timeMs)};
    }

    // Hyprland waits for 5 px before it picks a gesture and keeps them to
    // itself. This is everything since the fingers started moving.
    double travelled() const {
        return m_y;
    }

    // messages, shared by both routes; the trackpad reports up as negative
    static std::string started() {
        return "begin";
    }
    static std::string moved(double dy, uint32_t timeMs) {
        return std::format("update,{:.3f},{}", dy == 0 ? 0.0 : -dy, timeMs);
    }
    static std::string finished(bool cancelled, uint32_t timeMs) {
        return std::format("end,{},{}", cancelled ? 1 : 0, timeMs);
    }

  private:
    enum eAxis : uint8_t { AXIS_NONE, AXIS_VERTICAL, AXIS_HORIZONTAL };

    uint32_t m_fingers    = 0;
    uint64_t m_leaseUntil = 0;
    bool     m_claimed    = false;
    eAxis    m_axis       = AXIS_NONE;
    double   m_x = 0, m_y = 0;
};
