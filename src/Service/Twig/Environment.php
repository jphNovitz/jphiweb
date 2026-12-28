<?php

namespace App\Service\Twig;

use Twig\Environment as BaseEnvironment;

class Environment extends BaseEnvironment
{
    // Fixed list: no setter, so nothing leaks between requests in worker mode
    private const PRESET_GLOBALS = ['ea'];

    public function addGlobal(string $name, $value): void
    {
        $presetGlobals = self::PRESET_GLOBALS;

        if (in_array($name, $presetGlobals)) {
            $ref = (new \ReflectionObject($this))->getParentClass();

            $globalsProperty = $ref->getProperty('globals');
            $globalsProperty->setAccessible(true);

            $resolvedGlobalsProperty  = $ref->getProperty('resolvedGlobals');
            $resolvedGlobalsProperty->setAccessible(true);

            $globals = $globalsProperty->getValue($this);
            $resolvedGlobals = $resolvedGlobalsProperty->getValue($this);

            foreach ($presetGlobals as $global) {
                if ($name == $global) {
                    if ($resolvedGlobals !== null) {
                        $resolvedGlobals[$global] = null;
                    } else {
                        $globals[$global] = null;
                    }
                }
            }

            $globalsProperty->setValue($this, $globals);
            $resolvedGlobalsProperty->setValue($this, $resolvedGlobals);
        }

        parent::addGlobal($name, $value);
    }
}