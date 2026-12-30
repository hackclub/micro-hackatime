import fcntl
import os
import select
import signal
import struct
import subprocess
import termios
import threading


def take_terminal():
    for number in (signal.SIGHUP, signal.SIGINT, signal.SIGQUIT, signal.SIGTERM, signal.SIGPIPE):
        signal.signal(number, signal.SIG_DFL)
    fcntl.ioctl(0, termios.TIOCSCTTY, 0)


class Terminal:
    def __init__(self, argv, env, cwd, cols, rows, on_output):
        self.on_output = on_output
        self.master, slave = os.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        try:
            self.process = subprocess.Popen(
                argv,
                stdin=slave,
                stdout=slave,
                stderr=slave,
                env=env,
                cwd=cwd,
                start_new_session=True,
                preexec_fn=take_terminal,
            )
        finally:
            os.close(slave)
        self.stopping = threading.Event()
        self.reader = threading.Thread(target=self.read, daemon=True)
        self.reader.start()

    def read(self):
        while not self.stopping.is_set():
            try:
                if not select.select([self.master], [], [], 0.02)[0]:
                    continue
                data = os.read(self.master, 65536)
            except OSError:
                return
            if not data:
                return
            self.on_output(data)

    def write(self, data):
        while data:
            data = data[os.write(self.master, data):]

    def alive(self):
        return self.process.poll() is None

    def crash(self):
        self.process.kill()

    def kill_all(self):
        os.killpg(self.process.pid, signal.SIGKILL)

    def kill(self):
        if self.alive():
            self.process.kill()
        self.process.wait(10)
        self.close()

    def close(self):
        if self.master is None:
            return
        self.stopping.set()
        self.reader.join(2)
        os.close(self.master)
        self.master = None
